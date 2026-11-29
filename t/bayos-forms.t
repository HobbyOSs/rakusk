use v6;
use Test;
use lib 'lib';
use Rakusk;
use Rakusk::Grammar;
use Rakusk::Actions;

plan 5;

# bayos のソース (ipl.nas, system/alloca.nas 等) で使われているが
# rakusk が受け付けなかった書き方の回帰テスト。

subtest "signed hex literal in expression" => {
    my $actions = AssemblerActions.new;
    my $m = Assembler.parse("-0x8200-5+54+53", :actions($actions), :rule('exp'));
    ok $m, "expression parses";
    is $m.made.eval({}).value, -0x8200-5+54+53, "eval -0x8200-5+54+53";
    is-deeply assemble("[BITS 16]\nDW -0x10\n").binary.list, (0xF0, 0xFF), "DW -0x10";
}

subtest "DIV r/m" => {
    is-deeply assemble("[BITS 16]\nDIV BL\n").binary.list, (0xF6, 0xF3), "DIV BL";
    is-deeply assemble("[BITS 16]\nDIV AX\n").binary.list, (0xF7, 0xF0), "DIV AX";
    is-deeply assemble("[BITS 32]\nDIV EBX\n").binary.list, (0xF7, 0xF3), "DIV EBX";
}

subtest "IDIV r/m" => {
    is-deeply assemble("[BITS 16]\nIDIV BL\n").binary.list, (0xF6, 0xFB), "IDIV BL";
    is-deeply assemble("[BITS 32]\nIDIV ECX\n").binary.list, (0xF7, 0xF9), "IDIV ECX";
}

subtest "IMUL single operand" => {
    is-deeply assemble("[BITS 16]\nIMUL BL\n").binary.list, (0xF6, 0xEB), "IMUL BL";
    is-deeply assemble("[BITS 32]\nIMUL EAX\n").binary.list, (0xF7, 0xE8), "IMUL EAX";
    is-deeply assemble("[BITS 16]\nMUL BL\n").binary.list, (0xF6, 0xE3), "MUL BL (existing)";
}

subtest "JMP near indirect memory" => {
    is-deeply assemble("[BITS 32]\nJMP DWORD [ESP+EAX]\n").binary.list,
        (0xFF, 0x24, 0x04), "JMP DWORD [ESP+EAX]";
    is-deeply assemble("[BITS 32]\nJMP FAR [ESP+4]\n").binary.list,
        (0xFF, 0x6C, 0x24, 0x04), "JMP FAR [ESP+4] (existing)";
}
