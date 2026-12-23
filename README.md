# Kai

Content-addressed version control for projects with large files, and the server that shares them, in
one executable written in [Odin](https://odin-lang.org).

- **Large files are ordinary files.** Content is cut with FastCDC, addressed with BLAKE3 and
  compressed, so an edit stores and sends only the chunks that changed.
- **No staging and no lost work.** Your changes are a commit of their own, `@`. Every operation can
  be undone and redone: `kai undo`, `kai redo`.
- **Conflicts do not block.** A conflict is a value in the tree: commit, switch and publish go on,
  and `kai resolve` settles it when you choose.
- **Renames keep identity.** Each file has a `File_Id`, so a rename on one side merges with an edit
  on the other.
- **Locks the server enforces.** `kai lock` takes a file that cannot be merged, and the server
  refuses a publish that changes a path someone else locked.
- **A server you can host.** `kai serve` holds teams, roles, repositories, shared branches, invites,
  tokens and a build cache in one folder.
- **Private and signed.** Connections use Noise NNhfs with hybrid X25519 and ML-KEM-768 against
  later decryption by a quantum computer, the server's key is pinned, and every commit is signed
  with Ed25519.

Local commits, branches, merges and undo need no server.

## Build

Install Odin `dev-2026-12` and a C compiler (for SQLite). Then, on macOS or Linux:

```sh
scripts/build.sh --release                         # bin/kai
scripts/build.sh --release --target linux_arm64    # bin/kai-linux-arm64, one static file; needs ld.lld
scripts/test.sh                                    # every package, with a HOME of its own
scripts/test.sh store kai/hub                      # some of them
```

`ODIN=/path/to/odin` names a compiler that is not in `PATH`. The sources also have a Windows port,
which these scripts do not build and CI does not test.

## Quickstart

```sh
cd my-project
kai init                      # the folder becomes a workspace, on branch main
kai commit -m "First version"
kai status                    # what changed since; also diff and log
kai branch new-door           # start a branch
kai commit -m "Add the door"
kai switch main
kai merge new-door
kai undo                      # takes the merge back
```

`kai help` lists every command, and `kai <command> --help` its forms. `status`, `diff`, `log`,
`commit`, `branch`, `publish`, `pull` and others take `--json`.

## Share it

Run a server. It prints its address with its public key, and the operator secret that creates teams:

```sh
kai serve --root /var/lib/kai --public kai.example.com:7350
```

Create a team, publish the project and invite someone:

```sh
kai team me ana laptop
kai team new Studio --server kai.example.com:7350#<key> --operator <secret>
kai publish -m "First version" --team Studio
kai team invite Studio --role writer --name ben
```

They join and take the project:

```sh
kai join <invite>
kai clone Studio my-project
kai lock art/hero.psd         # before an edit nobody could merge
kai publish -m "New hero"
```

Without `--server`, `kai team new` uses the default server, `kai.mirai.net.ar`. `KAI_SERVER` names
another. With the server stopped, `kai serve --verify --root <folder>` checks all it holds.

## What it keeps where

| Path | Holds |
| --- | --- |
| `.kai/` in a workspace | The state of that workspace. It is never versioned. |
| `.kaiignore` in a workspace | The paths left out of it. |
| `~/.kai/store` | The commits and contents of this machine, and its key. `KAI_HOME` replaces `~/.kai`. |

From v1.0 on, a newer Kai reads every older commit and store. Both ends of a connection need the
same wire version. [docs/FORMAT.md](docs/FORMAT.md) has the formats and the contract.

## Layout

| Package | Role |
| --- | --- |
| `store` | Chunks, packs, refs and sweeps. |
| `kai` | Commits, trees, conflicts, the operation log, workspaces and the wire. |
| `kai/authority` | The server's documents and their rules, without I/O. |
| `kai/hub` | The server. |
| `kai/remote`, `kai/cache` | The clients of the server and of its build cache. |
| `kai/client`, `kai/cli`, `tools/kai` | The verbs of a workspace, the command line and the executable. |
| `std/*` | Diff, BLAKE3, compression, threads, processes and the base library. |

Packages import each other through the collection `kai:`, as `-collection:kai=.` sets. A program can
embed Kai through `client.Host` (what it knows of its projects) and `hub.Extension` (services it adds
to the server). The [Mirai](https://github.com/mirai-engine/mirai) engine, where Kai began, does.

## License

[MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE), at your option. See
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for the work of others it includes.
