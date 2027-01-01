# Kai

Content-addressed version control for projects with large files, and the server that shares them, in
one executable written in [Odin](https://odin-lang.org).

- **Large files are ordinary files.** Content is cut with FastCDC, addressed with BLAKE3 and
  compressed, so an edit stores and sends only the chunks that changed.
- **No staging and no lost work.** Your changes are a commit of their own, `@`. Every operation can
  be undone and redone: `kai undo`, `kai redo`.
- **Conflicts do not block.** A conflict is a value in the tree: commit, switch and push go on,
  and `kai resolve` settles it when you choose.
- **Renames keep identity.** Each file has a `File_Id`, so a rename on one side merges with an edit
  on the other.
- **Locks the server enforces.** `kai lock` takes a file that cannot be merged, and the server
  refuses a push that changes a path someone else locked.
- **A server you can host.** `kai serve` holds accounts, teams, repositories, proposals and
  a build cache in one folder. Add `--http` to serve the web app and API.
- **Private and signed.** CLI connections run over UDP with Noise IK and ML-KEM-768 against later
  decryption by a quantum computer, the server's key is pinned, and every commit is signed with
  Ed25519.

Local commits, branches and undo work offline. A linked repository checks its server before merging or landing into `main`.

## Build

Install Odin `dev-2026-12a`. Kai is Odin alone, with no C to compile. Then, on macOS or Linux:

```sh
scripts/build.sh --release                         # bin/kai
scripts/build.sh --release --target linux_arm64    # bin/kai-linux-arm64, one static file; needs ld.lld
scripts/test.sh                                    # every package, with a HOME of its own
scripts/test.sh store kai/hub                      # some of them
node --test kai/hub/web_app_test.mjs               # optional SPA tests with Node.js
```

`ODIN=/path/to/odin` names a compiler that is not in `PATH`. The sources also have a Windows port,
which these scripts do not build and CI does not test.

## Quickstart

```sh
cd my-project
kai init                      # the folder becomes a workspace, on branch main
kai commit -m "First version"
kai status                    # what changed since; also diff and log
kai branch new-door --here    # start a branch in this folder
kai commit -m "Add the door"
kai switch main
kai land new-door             # one commit on main
kai revert @-                 # undo that commit in a new one
```

`kai help` lists every command, and `kai <command> --help` its forms. `status`, `diff`, `log`,
`commit`, `branch`, `land`, `merge`, `revert`, `push`, `pull` and others take `--json`.

`kai branch` lists each local branch once. In a linked workspace it shows how
each tip compares with the server and lists remote-only branches below. Use a
plain name for the local tip or append `@remote` to select the server tip in
`diff`, `merge`, `restore` or `switch`.

```sh
kai diff new-door@remote
kai branch new-door --remote --protect
kai branch new-door --remote --unprotect
kai branch new-door --remote --remove
```

Omit `--remote` to change the local branch. Only remote removal accepts
`--force`, which can discard work outside main. Unprotect a branch before
removing it from the server.

## Isolated branches and linear landing

`kai branch lighting` opens a managed folder at the current branch tip and
leaves this folder on its branch. Use `--from main` or another revision to
choose the starting point. `--in <folder>` chooses your own folder. Kai tries
to clone matching files with copy-on-write and copies the rest. The reply
includes `path`, `cloned_bytes` and `copied_bytes`. Uncommitted edits stay in the
original folder (`uncommitted_left_in_source`). Use `--here` to take those
edits onto a branch in place. If local `main` is behind and dirty, the new
isolated branch starts at shared `main` and the original folder stays put.
If the two tips diverged, Kai starts from local `main` and reports
`main_diverged`. Reconcile the tips before landing.

Run `kai land lighting` in the clean target folder. Kai combines the committed
changes into one commit with the latest target as its only parent. In a linked
repository landing on `main` publishes that commit conditionally.
`published_commits` counts the landing and any earlier local commits newly
shared on `main`. If the merged files already match the target, Kai returns
`already: true` with the target revision and retires the temporary branch
without creating or publishing a commit. A local-only repository needs no
connection. To land exactly what you verified, pass the
full `revision` from each folder's `kai status --json`.

```sh
kai land lighting --expect-target "$target" --expect-source "$source" --json
```

A stale revision or a conflict stops the landing before the target moves.
A successful landing removes the temporary branch and its clean managed
folder. Check `cleanup` for folders kept because they are busy, contain edits
or unknown files, or were chosen with `--in`. Protected local branches stay
and advance when clean. Only the exact shared source revision can be retired.
If the local folder changes before `push` sends a revision, Kai reports
`branch_changed`. Edits captured during publication stay uncommitted on
top of the pushed revision. If `push` or `land` succeeds on the server but
cannot finish locally, the error includes `published: true`. Check the
published branch and pull it before retrying.

Plain `kai log` reads local history and cached device information. Use
`kai status` to refresh the shared state.

`status --json` and `branch --json` distinguish the current branch `revision`
from the working copy and `shared_revision`. Check `remote_checked`, `offline`
and `sync` before relying on the shared tip. Unknown `ahead` and `behind` are
`null`. An implicit pull on an unpublished topic branch asks for an explicit
target. A cached offline pull never claims to be up to date.

A failed command returns a nonzero exit code. With `--json`, check `error`
for `branch_busy`, `branch_changed`, `dirty_branch`, `merge_conflicts`, `target_changed`,
`offline` or `other_store`. A lock timeout includes `path` and `ran`.
Conflicts include `conflicts` and `conflict_paths`. A regular `merge` leaves
conflicts in the working copy for `kai resolve`.

In a project of [Nexus Lang](docs/NEXUS.md), a commit carries the code `nxc` keeps in `.kai/nx`, and
two branches that changed different declarations of a module merge without a conflict.

## Connect a device

```sh
kai signup --handle ana --name "Ana Torres" --device laptop   # create an account
kai whoami
kai repos [--json]
kai login --device pc            # on a second device: shows a code, valid for 10 minutes
kai approve ABCD-EFGH            # on the first one, with the actual code
```

Creating an account prints a 128-bit recovery code once. Keep it offline: it gives
the account back, with a new passkey in the web app, if you lose every device.
It needs an interactive terminal, so the code never reaches a log. Only `kai signup`,
and `kai join --handle <name>` with an invitation, create an account. `kai push`
never does.

`kai login` signs in again on a linked device, and asks to join an account on a new
one. A server with a web app also gets you a link that approves the device in one
click from a signed-in browser. On a desktop terminal, `kai login` opens it for you.

A handle has 3 to 24 letters, digits, `-` or `_` and starts with a letter. Words
like `admin`, `root` or `kai` are [reserved](docs/FORMAT.md#authority-v2). An
account made by an invitation has no recovery code until you generate one in
**Cuenta y seguridad** on the web.

Kai uses the pinned default server at `kai.mirai.net.ar`. To select your host, pass
`--server 'host:7350#key'` to `signup`, `login` or `join`. Set `KAI_SERVER` to change the default.
Pairing links a new device to your account. A repository or team invitation
grants access to a separate account.

## Share a project

```sh
cd my-project
kai push                          # first push creates a personal, private repository
kai push -m "New hero"            # commit changes and push the current branch
kai pull                          # bring in changes from the server
kai members add @ben --role writer
kai members invite --role reader --days 3 --uses 2 --label "Playtest"
kai members invites
kai members revoke <id>
kai members remove @ben
```

Both `members add` and `members invite` accept `reader`, `writer` (the default)
and `admin`. Invitations allow one use by default. Use `--uses 0` for unlimited
uses until expiry or revocation.

On a collaborator's machine, use the invitation code or an HTTPS or HTTP invite
link. A valid invitation can create an account on a closed host.

```sh
kai join ABCD-EFGH-JKLM --handle ben
kai clone ana/my-project
cd my-project
kai lock art/hero.psd             # a writer reserves the path before editing
kai lock art/hero.psd --release
```

Use `kai access` to inspect ownership and visibility. Before `kai access public`
succeeds, the server checks branch and open proposal history for filenames that
suggest credentials. There is no `kai access --force` override. Deleting a file in
a later commit still leaves it in history. `kai access private` restricts subsequent
reads. Use `kai push --public` for a new public project.

The scanner allows the exact template filenames `.env.example`, `.env.sample`,
`.env.template` and `.env.dist` at any depth, ignoring case. It still blocks
`.env`, `.env.local`, `.env.production`, `credentials.json`, `*.pem` and `*.key`.
The default `.kaiignore` excludes `.env.*` independently. Review the contents of
any templates before tracking them because the scanner only checks names.

```sh
kai team new studio "Studio"
kai access transfer studio
kai team invite studio --role writer --days 7
kai team stats studio
kai access transfer personal
```

Use `kai push --team studio` on the first push to start under team ownership.
Transferring a repository requires admin rights on both owners. A repository
admin grant alone does not authorize a transfer.

## Work across machines

```sh
kai branch lighting --here        # start work in the current folder
kai push --wip                    # save work in progress without moving a shared branch
kai pull --wip laptop             # on another device, resume the laptop copy
kai log --backups                 # inspect unpushed commits backed up on the server
kai clean --remote <id>           # retire a specific backup
```

`kai clean --remote` without an ID retires all eligible backups for this device.
A commit made while the server is away stands on this machine, and its backup goes up with the next
commit or push.

## Review a change

A proposal can start as a task and collect competing solutions. Use the number
printed by `new` in place of `1`. Submit the commit you want reviewed from the CLI.

```sh
kai proposal new -m "Improve lighting" --body "Keep the scene readable" --target main
kai proposal submit 1 -m "Softer shadows"
kai proposal list --open
kai proposal show 1
kai proposal checkout 1/1
kai proposal comment 1 --solution 1 --file scene.gd --line 12 -m "Check this value"
kai proposal review 1/1 --approve
kai proposal merge 1/1
```

`kai proposal submit 1 --solution 1` updates an existing solution. A writer can
fast-forward the target to the winner. Other open solutions close automatically.
Use `kai proposal close 1` to end the discussion without merging.

## Host Kai and the web app

```sh
kai serve --root /var/lib/kai --public kai.example.com:7350 \
  --http 127.0.0.1:8080 --http-public https://kai.example.com
```

The server prints its pinned UDP address and a private operator secret. Keep the
secret on the operator's machine. Closed servers accept new accounts with a live
invitation or the operator secret. Use `--open` for public signup, limited to
three successful registrations per address per rolling day across HTTP and UDP.

HTTP is optional. Set `--http-public` to the exact browser origin with a lowercase
hostname. Omit default ports. Bind to loopback behind an HTTPS proxy,
forward `X-Forwarded-Proto: https`, and disable buffering for `/api/v1/events`.
Configure the proxy to overwrite `X-Real-IP` with the client address. Kai uses it
only with `--http-public` and a peer of `127.0.0.1` or `::1`, for rate limits and to
tell whether a device to pair is on the network of the browser that approves it.
Local passkeys require `http://localhost:<port>`. Opening the app at
`127.0.0.1` won't work for passkeys. With the server stopped,
`kai serve --verify --root /var/lib/kai` checks stored data.

To keep what repositories hold in an S3 or R2 bucket, add `--s3-endpoint https://<host>` and
`--s3-bucket <name>`, or set `KAI_S3_ENDPOINT` and `KAI_S3_BUCKET`. The keys come only from
`KAI_S3_ACCESS_KEY_ID` and `KAI_S3_SECRET_ACCESS_KEY` in the environment of the server, which needs
`curl` on its PATH. Objects go under the prefix `kai`, or the one `--s3-prefix` gives.

### Sign in and pair devices

Choose **Crear cuenta** to register a passkey. For signup and sign-in, Kai
suggests the local authenticator (Touch ID or Windows Hello). The browser
decides which methods to offer and can still use external keys. Save the one-time
128-bit recovery code offline. **Recuperar cuenta** replaces all previous passkeys,
unlinks Google, ends all web sessions and issues a new recovery code. Native keys remain paired.
In **Cuenta y seguridad**, you can generate or replace a recovery code, close
other web sessions, add a passkey or revoke a passkey or device. Keep at least
one active credential. Credential changes and pairing approvals require a
passkey login or a CLI token redeemed within the last ten minutes. A Google login
within that window also qualifies while the account has no passkeys. The server
stores passkey public keys and a `recovery_hash` in the user document.

To link a device, run `kai login` on it, or start from a native app. Open the link it
shows in a signed-in browser, or enter its code in **Cuenta y seguridad**. If the
request comes from another network than the browser, type the code from the
device's screen: a link someone sent you is not enough to let their device in.
The request expires after ten minutes. `kai approve <code>` does the same with
no browser. See [Pairing](docs/FORMAT.md#pairing) for the protocol and the
[authentication API](docs/FORMAT.md#http-api-v1) for `/api/v1/auth/register/*`,
`login/*`, `device/*`, `passkeys` and `devices`.

#### Optional Google sign-in

Register an OAuth web client with Google. Set the authorized redirect URI to
`<http-public>/api/v1/auth/google/callback`, for example
`https://kai.example.com/api/v1/auth/google/callback`. Supply
`KAI_GOOGLE_CLIENT_ID` and `KAI_GOOGLE_CLIENT_SECRET` in the server environment
and ensure `curl` is on its PATH. Without either value or `--http-public`, the
buttons stay hidden and the Google routes return 404.

**Continuar con Google** starts OpenID Connect (OIDC) with PKCE. Kai requests
only `openid` and keeps a hash of the Google subject. It never saves Google
email, profile data or tokens. The server exchanges the code directly with
Google over HTTPS and checks the browser cookie, state, nonce, issuer, audience
and expiry. The [Google API contract](docs/FORMAT.md#google-sign-in) covers
`POST /api/v1/auth/google/start`, `GET /api/v1/auth/google/callback`,
`POST /api/v1/auth/google/finish` and `DELETE /api/v1/auth/google`.

An unrecognized Google account can pick a new handle under the same signup
rules as passkeys. No recovery code is issued on Google signup. Add a passkey
and generate a recovery code in **Cuenta y seguridad**. Existing users can
choose **Ya tengo cuenta Kai**, sign in with a passkey or CLI token and confirm
the handle, or link Google directly from their account settings. Unlinking
ends Google sessions and requires another active credential. Existing links
work even when public signup is closed.

#### CLI tokens

For a CLI or agent integration, run

```sh
kai login --web
kai login --web --json            # token and URL for a browser integration
```

Open `<origin>/#token=<token>` within **60 seconds**. The browser removes the
fragment, shows which account the link opens and signs in once you confirm. It
redeems the single-use `Web_Token` via `POST /api/v1/auth/redeem`.
Without `--http-public`, paste the token under **Iniciar sesión → Token de CLI**.
Sessions survive restarts and expire after seven days, logout, recovery or revocation
of their source credential. Public visitors can browse code and review history.
Members can see private files on main and manage access according to their role.
The web app supports proposal discussions, comparisons, reviews, merges and locks.

Choose **Nuevo repositorio** to create a private or public repository under your
account or a team you administer. You can clone it immediately, or run the setup
command in a project folder with the same name. For a personal private repository,
use `kai init && kai push`. For a team or public repository, the page includes
`--team <handle>` or `--public` as needed.

The [HTTP API](docs/FORMAT.md) accepts `POST /api/v1/repos` with a name, optional
owner (default `personal`) and visibility (default `private`). It returns 201 and
a clone command. `PATCH /api/v1/repos/:owner/:name/access` applies the same
server check as the CLI and rejects the `force` field. Both calls require a
session cookie and `X-Kai-Requested: 1`.

## Share files with repository members

```sh
kai private add .env
kai private add 'secrets/**'
kai private list --json
kai push
```

The patterns in `.kaiprivate` are public. Members get matching files on clone and pull, and writers
share changes on push. An explicit private match takes precedence over a matching `.kaiignore` rule,
including the default for `.env`. To keep a file on your machine alone, leave it in `.kaiignore`
and remove any matching private rule with `kai private remove <pattern>`.

Private files have one shared history across branches. Switching branches leaves them in place.
If two members change the same line, edit the conflict markers and push again. The server stores
these files separately and can read their contents. Adding a rule leaves earlier
versions in public history.

## What it keeps where

| Path | Holds |
| --- | --- |
| `.kai/` in a workspace | The state of that workspace. It is never versioned. |
| `.kaiignore` in a workspace | The paths left out of it. |
| `~/.kai/store` | Commits and contents shared with Mirai. `KAI_HOME` replaces `~/.kai`. |
| `~/.kai/identity` | The device key. A custom store keeps `identity` inside its root. `KAI_HOME` replaces `~/.kai`. |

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
to the server); `Host.program` is the name messages give its commands. The
[Mirai](https://github.com/mirai-engine/mirai) engine, where Kai began, does: it holds a copy of
`kai/`, `store/` and `transport/` at one commit of this repository, where every change to them lands
first, and compiles them over its own `std/`.

## License

Kai is licensed under [Apache-2.0](LICENSE) with the following exceptions.

- The data compressor in [std/compressor/data](std/compressor/data/LICENSE) uses MPL-2.0.
- The Kai Hub server in [kai/hub](kai/hub/LICENSE) uses AGPL-3.0.

See [NOTICE](NOTICE) for attribution and [third-party notices](THIRD_PARTY_NOTICES.md)
for the licenses of included third-party work.
