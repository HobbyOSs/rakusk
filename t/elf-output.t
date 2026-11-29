use v6;
use Test;
use lib 'lib';
use Rakusk;

plan 3;

# ELF 出力の最小テスト。対象は bayos の naskfunc.nas と同じ形:
# [FORMAT "WCOFF"] のソースを --format 相当の指定で ELF に上書きする。
my $src = q:to/EOS/;
[FORMAT "WCOFF"]
[BITS 32]
        GLOBAL  _io_hlt
        EXTERN  _inthandler21
_io_hlt:
        HLT
        RET
_asm_inthandler21:
        CALL    _inthandler21
        RET
EOS

my $bin = assemble($src, :format('elf')).binary;
my @b = $bin.list;

sub u16(@b, $o) { @b[$o] +| (@b[$o+1] +< 8) }
sub u32(@b, $o) { @b[$o] +| (@b[$o+1] +< 8) +| (@b[$o+2] +< 16) +| (@b[$o+3] +< 24) }
subtest "ELF header" => {
    is-deeply @b[0..3], (0x7f, 0x45, 0x4c, 0x46), "magic";
    is @b[4], 1, "ELF32";
    is @b[5], 1, "little endian";
    is u16(@b, 16), 1, "ET_REL";
    is u16(@b, 18), 3, "EM_386";
};

my $shoff = u32(@b, 32);
my $shnum = u16(@b, 48);
my $shstrndx = u16(@b, 50);
my $shstr_off = u32(@b, $shoff + $shstrndx * 40 + 16);

sub name-at($str_off, $name_off) {
    my $s = '';
    my $p = $str_off + $name_off;
    while @b[$p] != 0 { $s ~= @b[$p].chr; $p++; }
    $s;
}

my %sec;
for 0..$shnum-1 -> $i {
    my $base = $shoff + $i * 40;
    %sec{name-at($shstr_off, u32(@b, $base))} = {
        type => u32(@b, $base + 4),
        off  => u32(@b, $base + 16),
        size => u32(@b, $base + 20),
        link => u32(@b, $base + 24),
        info => u32(@b, $base + 28),
        entsize => u32(@b, $base + 36),
    };
}

subtest "sections and symbols" => {
    ok %sec<.text>:exists, ".text exists";
    ok %sec<.symtab>:exists, ".symtab exists";
    ok %sec<.rel.text>:exists, ".rel.text exists";

    my $sym = %sec<.symtab>;
    my $str_off = %sec<.strtab><off>;
    my %syms;
    my $count = ($sym<size> / $sym<entsize>).Int;
    for 0..$count-1 -> $i {
        my $base = $sym<off> + $i * $sym<entsize>;
        my $name = name-at($str_off, u32(@b, $base));
        %syms{$name} = {
            value => u32(@b, $base + 4),
            info  => @b[$base + 12],
            shndx => u16(@b, $base + 14),
            idx   => $i,
        };
    }
    # ローカル (null, .text, file) が先、sh_info = 3
    is $sym<info>, 3, "sh_info points past the local symbols";
    is %syms<_io_hlt><shndx>, 1, "_io_hlt is defined in .text";
    is %syms<_io_hlt><value>, 0, "_io_hlt value";
    is %syms<_inthandler21><shndx>, 0, "_inthandler21 is undefined (extern)";
    ok %syms<_io_hlt><idx> > $sym<info> - 1, "globals come after locals";
};

subtest "R_386_PC32 relocation" => {
    my $rel = %sec<.rel.text>;
    is $rel<size>, 8, "one relocation entry";
    my $r_off = u32(@b, $rel<off>);
    my $r_info = u32(@b, $rel<off> + 4);
    is $r_info +& 0xff, 2, "type is R_386_PC32";
    # CALL は .text の 2 バイト目 (HLT, RET の後) から始まり、再配置は
    # その書き込み位置 (オペコードの次バイト = 3) を指す
    is $r_off, 3, "relocation offset points at the call displacement";
    is-deeply @b[%sec<.text><off> + $r_off .. %sec<.text><off> + $r_off + 3],
        (0xfc, 0xff, 0xff, 0xff), "in-place addend is -4 for ELF PC32";
};
