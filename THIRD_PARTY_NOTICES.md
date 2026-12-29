# Third-party notices

Kai is licensed under [Apache-2.0](LICENSE) with the following exceptions.

- The data compressor in [std/compressor/data](std/compressor/data/LICENSE) uses MPL-2.0.
- The Kai Hub server in [kai/hub](kai/hub/LICENSE) uses AGPL-3.0.

The third-party work listed below retains its own licenses.
All of it ends up in the `kai` executable, except where an entry says otherwise. The texts of the
licenses are at the [end](#license-texts).

## Libraries

- **Odin** `base` and `core` (BSD-3-Clause; © 2016-2025 Ginger Bill), <https://odin-lang.org>.
- **musl 1.2.5** (MIT; © 2005-2020 Rich Felker, et al.), <https://musl.libc.org>, as Alpine's
  `musl-dev` package builds it. Not in this repository: `scripts/build.sh --target linux_arm64`
  downloads it and links it statically.
- **compiler-rt 17.0.6** (Apache-2.0 WITH LLVM-exception; © LLVM Project contributors),
  <https://compiler-rt.llvm.org>, its `libclang_rt.builtins-aarch64.a` as Alpine's `compiler-rt`
  package builds it. Downloaded and linked like musl.

## Adapted code

Parts of Kai are rewrites in Odin of the algorithms of these projects.

- **BLAKE3** (CC0 1.0, Apache-2.0, or Apache-2.0 with LLVM exceptions;
  © 2019 Jack O'Connor and Samuel Neves), <https://github.com/BLAKE3-team/BLAKE3>.
  `std/blake3`, translated from the reference implementation under CC0 1.0, with test vectors.
- **Jujutsu `jj-lib`** (Apache-2.0; © 2020 The Jujutsu Authors), <https://github.com/jj-vcs/jj>,
  and **imara-diff** (Apache-2.0; © Pascal Kuthe), <https://github.com/pascalkuthe/imara-diff>.
  `std/diff`, the histogram line diff over interned lines and the three-way merge of its hunks,
  altered.
- **eco** (MIT; © 2026 The Mirai Authors), <https://github.com/mirai-engine/eco>, commit
  `b5c2487`. `transport`, its `src/transport` with its tests, altered: an endpoint or a connection
  with no memory to begin is refused, no child process inherits its sockets, a refusal carries a
  code of the application (the one addition to the wire), datagrams keep room for the extension,
  messages may be ordered, a coordinator may end a relay, and the congestion control allows for
  jitter.
- **Lore** (MIT; © 2026 Epic Games, Inc.), <https://github.com/EpicGames/lore>.
  The streaming windows of the chunker of `store/chunk.odin`, and the reservation of a range of a
  pack under its lock, written outside it, a failed write giving its range back unless another
  was reserved after it, of `stage_write`, `reserve_locked` and `land_locked` in
  `store/pack.odin`, altered.
- **Godot Engine** (MIT; © 2014-present Godot Engine contributors, © 2007-2014 Juan Linietsky,
  Ariel Manzur), <https://github.com/godotengine/godot>, and **Odin** `core:os` (BSD-3-Clause;
  © 2016-2025 Ginger Bill), <https://odin-lang.org>. The start of a process of
  `std/subprocess/subprocess_posix.odin`, altered.
- **Zstandard 1.5.7** (BSD-3-Clause; © Meta Platforms, Inc. and affiliates),
  <https://github.com/facebook/zstd>. MDC4's Huffman tables, bitstreams and histograms in
  `std/compressor/data` are modified Odin ports of the upstream entropy code (`huf_compress.c`,
  `huf_decompress.c`, `hist.c`, `bitstream.h` and `entropy_common.c`). MDC4 also uses the concepts
  of SIMD row hashing, sparse long-distance matching and repeating Huffman tables from Zstandard,
  with Mirai's own layout and search. See `std/compressor/data/LICENSE-zstd.txt`.
- **XZ Utils** (0BSD) and the **LZMA SDK** (public domain). The x86-64 and ARM64 branch address
  transforms in `std/compressor/data/branch.odin` use the BCJ concept with original Odin SIMD
  scanning, operand layout and reversible translations.

The cuts of `store/chunk.odin` follow the published FastCDC 2020 algorithm (Xia et al., "The Design
of Fast Content-Defined Chunking for Data Deduplication Based Storage Systems", IEEE TPDS 2020). It
includes no code of an implementation, and its gear table is Kai's own.

## License texts

### MIT

> Permission is hereby granted, free of charge, to any person obtaining a copy of this software
> and associated documentation files (the "Software"), to deal in the Software without
> restriction, including without limitation the rights to use, copy, modify, merge, publish,
> distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the
> Software is furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all copies or
> substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING
> BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
> NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM,
> DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
> OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

### BSD-3-Clause

> Redistribution and use in source and binary forms, with or without modification, are
> permitted provided that the following conditions are met:
>
> 1. Redistributions of source code must retain the above copyright notice, this list of
>    conditions and the following disclaimer.
> 2. Redistributions in binary form must reproduce the above copyright notice, this list of
>    conditions and the following disclaimer in the documentation and/or other materials
>    provided with the distribution.
> 3. Neither the name of the copyright holder nor the names of its contributors may be used to
>    endorse or promote products derived from this software without specific prior written
>    permission.
>
> THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS
> OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF
> MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE
> COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
> EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE
> GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
> ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING
> NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED
> OF THE POSSIBILITY OF SUCH DAMAGE.

### Apache-2.0

The text is in [LICENSE](LICENSE).
