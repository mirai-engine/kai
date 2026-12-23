package main

import "core:os"
import "kai:kai/cli"

// kai: Kai by itself, client and server, over any folder (kai/cli). It links
// no SDL, GPU, audio or editor code, so it also builds as one static file for
// a small Linux server: `scripts/build.sh --release --target linux_arm64`.
main :: proc() {os.exit(cli.run(os.args[1:]))}
