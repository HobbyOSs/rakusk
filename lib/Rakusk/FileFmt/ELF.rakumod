use v6;
use Rakusk::Util;

unit role Rakusk::FileFmt::ELF;

my constant SHT_NULL     = 0;
my constant SHT_PROGBITS = 1;
my constant SHT_SYMTAB   = 2;
my constant SHT_STRTAB   = 3;
my constant SHT_NOBITS   = 8;
my constant SHT_REL      = 9;

my constant SHF_WRITE     = 0x1;
my constant SHF_ALLOC     = 0x2;
my constant SHF_EXECINSTR = 0x4;

my constant STB_LOCAL  = 0;
my constant STB_GLOBAL = 1;
my constant STT_NOTYPE  = 0;
my constant STT_SECTION = 3;
my constant STT_FILE    = 4;

my constant SHN_UNDEF = 0;
my constant SHN_ABS   = 0xfff1;

my constant R_386_PC32 = 2; # kind 'REL32' に対応

# ELF32 リロケータブル形式で包む。セクション構成は COFF 版と同じく
# .text のみが中身を持ち、.data/.bss は空。
# 再配置は { offset, symbol, kind } の形式に寄らない形で渡される。
method wrap-elf(%symbols, $output, $source_file_name, @global_symbols, @extern_symbols, @relocations = [], @symbol_order = []) {
    my $text_size = $output.elems;

    my @all_externs = @extern_symbols.unique;
    my @all_globals = @global_symbols.unique;

    # --- セクション名の文字列表 (.shstrtab) ---
    my @sec_names = <.text .data .bss .symtab .strtab .rel.text .shstrtab>;
    my $shstrtab = Buf.new(0);
    my %sh_name_off;
    for @sec_names -> $n {
        %sh_name_off{$n} = $shstrtab.elems;
        $shstrtab.append($n.encode('ascii'));
        $shstrtab.push(0);
    }

    # --- シンボル表 ---
    # 並び: null, .text (section), file のローカルを先に置き、
    # その後に GLOBAL (定義済み), EXTERN (未定義) を並べる。
    # sh_info は最初の非ローカルシンボルの番号。
    my @syms;
    @syms.push({ name => '', value => 0, info => 0, shndx => SHN_UNDEF });
    @syms.push({ name => '.text', value => 0,
                 info => (STB_LOCAL +< 4) +| STT_SECTION, shndx => 1 });
    @syms.push({ name => $source_file_name, value => 0,
                 info => (STB_LOCAL +< 4) +| STT_FILE, shndx => SHN_ABS });
    for @all_globals -> $name {
        @syms.push({ name => $name, value => %symbols{$name} // 0,
                     info => (STB_GLOBAL +< 4) +| STT_NOTYPE, shndx => 1 });
    }
    for @all_externs -> $name {
        @syms.push({ name => $name, value => 0,
                     info => (STB_GLOBAL +< 4) +| STT_NOTYPE, shndx => SHN_UNDEF });
    }
    my $sh_info = 3;

    my %sym_idx;
    for @syms.kv -> $i, $s {
        %sym_idx{$s<name>} = $i if $s<name> ne '';
    }

    # --- シンボル名の文字列表 (.strtab) ---
    my $strtab = Buf.new(0);
    my %name_off = '' => 0;
    for @syms -> $s {
        my $n = $s<name>;
        next if $n eq '' || %name_off{$n}.defined;
        %name_off{$n} = $strtab.elems;
        $strtab.append($n.encode('ascii'));
        $strtab.push(0);
    }

    my $symtab = Buf.new;
    for @syms -> $s {
        $symtab ~= pack-le(%name_off{$s<name>}, 32); # st_name
        $symtab ~= pack-le($s<value>, 32);           # st_value
        $symtab ~= pack-le(0, 32);                   # st_size
        $symtab ~= pack-le($s<info>, 8);             # st_info
        $symtab ~= pack-le(0, 8);                    # st_other
        $symtab ~= pack-le($s<shndx>, 16);           # st_shndx
    }

    # --- 再配置 (.rel.text) ---
    my $rel = Buf.new;
    for @relocations -> $r {
        $rel ~= pack-le($r<offset>, 32);                              # r_offset
        $rel ~= pack-le(((%sym_idx{$r<symbol>} // 0) +< 8) +| R_386_PC32, 32); # r_info
    }

    # --- レイアウト ---
    my $ehsize = 52;
    my $num_sections = 8;
    my $text_off     = $ehsize;
    my $data_off     = $text_off + $text_size;
    my $symtab_off   = $data_off;
    my $strtab_off   = $symtab_off + $symtab.elems;
    my $rel_off      = $strtab_off + $strtab.elems;
    my $shstrtab_off = $rel_off + $rel.elems;
    my $shoff        = $shstrtab_off + $shstrtab.elems;
    my $pad          = (4 - $shoff % 4) % 4;
    $shoff += $pad;

    my sub sh($name, $type, $flags, $off, $size, $link, $info, $align, $entsize) {
        my $b = Buf.new;
        $b ~= pack-le(%sh_name_off{$name} // 0, 32);
        $b ~= pack-le($type, 32);
        $b ~= pack-le($flags, 32);
        $b ~= pack-le(0, 32); # sh_addr
        $b ~= pack-le($off, 32);
        $b ~= pack-le($size, 32);
        $b ~= pack-le($link, 32);
        $b ~= pack-le($info, 32);
        $b ~= pack-le($align, 32);
        $b ~= pack-le($entsize, 32);
        $b;
    }

    my $shdrs = Buf.new;
    $shdrs ~= sh('', SHT_NULL, 0, 0, 0, 0, 0, 0, 0);
    $shdrs ~= sh('.text', SHT_PROGBITS, SHF_ALLOC +| SHF_EXECINSTR, $text_off, $text_size, 0, 0, 1, 0);
    $shdrs ~= sh('.data', SHT_PROGBITS, SHF_WRITE +| SHF_ALLOC, $data_off, 0, 0, 0, 1, 0);
    $shdrs ~= sh('.bss', SHT_NOBITS, SHF_WRITE +| SHF_ALLOC, $data_off, 0, 0, 0, 1, 0);
    $shdrs ~= sh('.symtab', SHT_SYMTAB, 0, $symtab_off, $symtab.elems, 5, $sh_info, 4, 16);
    $shdrs ~= sh('.strtab', SHT_STRTAB, 0, $strtab_off, $strtab.elems, 0, 0, 1, 0);
    $shdrs ~= sh('.rel.text', SHT_REL, 0, $rel_off, $rel.elems, 4, 1, 4, 8);
    $shdrs ~= sh('.shstrtab', SHT_STRTAB, 0, $shstrtab_off, $shstrtab.elems, 0, 0, 1, 0);

    # --- ELF ヘッダ ---
    my $bin = Buf.new;
    $bin ~= Buf.new(0x7f, 0x45, 0x4c, 0x46, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0); # e_ident (ELF, 32bit, LE)
    $bin ~= pack-le(1, 16);       # e_type = ET_REL
    $bin ~= pack-le(3, 16);       # e_machine = EM_386
    $bin ~= pack-le(1, 32);       # e_version
    $bin ~= pack-le(0, 32);       # e_entry
    $bin ~= pack-le(0, 32);       # e_phoff
    $bin ~= pack-le($shoff, 32);  # e_shoff
    $bin ~= pack-le(0, 32);       # e_flags
    $bin ~= pack-le($ehsize, 16); # e_ehsize
    $bin ~= pack-le(0, 16);       # e_phentsize
    $bin ~= pack-le(0, 16);       # e_phnum
    $bin ~= pack-le(40, 16);      # e_shentsize
    $bin ~= pack-le($num_sections, 16); # e_shnum
    $bin ~= pack-le(7, 16);       # e_shstrndx

    $bin ~= $output;
    $bin ~= $symtab;
    $bin ~= $strtab;
    $bin ~= $rel;
    $bin ~= $shstrtab;
    $bin ~= Buf.new(0 xx $pad);
    $bin ~= $shdrs;

    return $bin;
}
