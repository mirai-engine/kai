# The code of Nexus Lang in a workspace

A commit of a Nexus project may attach its code as a tree instead of text (`NXAS` in
[FORMAT.md](FORMAT.md#records)). Kai keeps it with the files of the commit, and `nxc` edits and compiles
it in the folder. This is what each one may count on.

## What a commit holds

- **Root.** A folder with one folder for each module, `m-<module>`.
- **Module.** `m` describes it. A declaration is two records named by its `DefId`, 32 hex digits:
  `<id>` is what it does and `<id>.p` how it is shown. `d`, when there, holds pairs of them packed by
  `DefId` with the codec of `os/kai/folio` of Nexus (literal runs and copies, not zstd).
- **Inheritance.** A commit that attaches no code has that of its parents, merged when it has several.
  One that takes the code away attaches the folder of nothing. `kai-cli` of Nexus reads both alike.

Every commit Kai writes attaches its code when there is any.

## The files in `.kai`

| File | Who writes it | What it is |
| --- | --- | --- |
| `nx` | `nxc` and Kai | The address of the root, 64 hex digits and a line end. |
| `nx-base` | Kai alone | The root Kai left in `nx` last, in the same form. |
| `packs/local/meta/<blake3>.mpak` | `nxc` and Kai | The objects `nxc` reads (MPAK 1, kind 0). |
| `packs/local/data/<blake3>.mpak` | `kai-cli` of Nexus | Read when it is there (kind 1). |
| `nx-catalog`, `nx-checked`, `nx-tests` | `nxc` alone | Made again from the rest. Kai removes them with the folder. |

1. **`nxc` writes packs first and `nx` last**, each whole through a rename. Nothing else tells Kai: the
   next `kai` command sees that `nx` is not `nx-base` and takes what changed.
2. **Kai does the same**: every chunk of the code is in `packs` before `nx` names it, so `nxc` never
   reads the store of Kai. Packs of a sibling folder are hard links.
3. **`nxc` must not write or read `nx-base`.**
4. **`nx` that is not there is no change.** Kai writes it again when the commit has code. To take the
   code away, name the folder of nothing; Kai then removes `nx`.
5. **The lock is a `flock` of the folder `.kai`**, which `nxc` holds while it works and Kai only while
   it writes `packs` and `nx`. Kai waits two seconds, says so and writes it with the next command.
   `.kai/lock` is another lock, of Kai alone.
6. `nx` that changed while Kai was working stays as it is, and the next command merges it.

`kai-cli` of Nexus keeps its own `.kai/workspace`, so one folder is of one client or of the other.

The store of the machine (`~/.kai/store`, `--store`) holds the same objects under the same addresses in
its own packs (`kai store 1`). A snapshot copies there what `nx` names and the store lacks, and from then
on commits, branches, pushes and backups need no `packs`. `nxc` needs no change to work this way. One
that read `kai store 1` itself would save the copy in `packs`.

## Commands

- `status`, `diff` and `log` take the code for a change like a file, at `.kai/nx`. With `--json`,
  `status` and `diff` add `code`: `root`, `before`, `change`, `here`, `changes` (`module`, `name`, `id`,
  `change`) and `conflicts` (`path`, `module`, `name`, `id`, `sides`). `change` is `shown` when only the
  names, comments or place of a declaration changed.
- `commit <files>` leaves the code for the next commit. Name `.kai/nx` among them to take it.
- `restore <commit>` brings the code too, and `restore <commit> .kai/nx` the code alone.
- `switch`, `branch`, `pull`, `land`, `revert`, `undo` and `redo` leave in `.kai/nx` the code of the
  commit they stand on, and remove it when there is none.

## Merges

Each declaration merges on its own by its `DefId`, and a type part by part: two people who change two
functions of a module never conflict. Files and imports of a module that both changed stay as ours has
them. The result has the same root as `mergeCode` of `os/kai/vcs/library.nx` gives.

A declaration both changed apart is a conflict, named `nx:<module>.<name>` in `conflict_paths` and by
`kai resolve` (with `@<DefId>` when two have the same name). It stops a push and a landing.

```sh
kai resolve                            # lists it
kai resolve nx:shop.Item.save --ours   # or --theirs; nx:<DefId> names it too
kai resolve .kai/nx --theirs           # every declaration
```

Writing the declaration again with `nxc` settles it as well.

## Checking it

`scripts/test.sh kai kai/client kai/cli` uses records made by hand. `NXC=<nxc> scripts/nexus.sh` runs
the commands above against a real `nxc`.
