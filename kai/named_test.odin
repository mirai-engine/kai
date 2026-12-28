package kai

import "core:testing"

// A program that embeds Kai says its own name for the commands, and nothing else changes.
@(test)
a_message_names_the_commands_as_the_program_runs_them :: proc(t:^testing.T) {
    for c in ([]struct {text,said:string}{
        {"kai pull takes it, then push again","mirai kai pull takes it, then push again"},
        {"kai: --store needs a folder","mirai kai: --store needs a folder"},
        {"commit it (kai commit) or `kai undo`: kai redo\nkai log","commit it (mirai kai commit) or `mirai kai undo`: mirai kai redo\nmirai kai log"},
        {"mirai kai pull, then kai push","mirai kai pull, then mirai kai push"},
        {"Kai of /home/kai at the.kai host kai-1 mokai it, .kai/ and kai","Kai of /home/kai at the.kai host kai-1 mokai it, .kai/ and kai"},
        {"",""},
    }) {
        testing.expect_value(t,named("mirai kai",c.text),c.said)
        testing.expect_value(t,named("mirai kai",c.said),c.said)
        for program in ([]string{"","kai"}) {testing.expect_value(t,named(program,c.text),c.text)}
    }
}
