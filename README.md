# tools-from-sauce

A collection of shell scripts to build performance-critical or customized CLI tools directly from upstream source code.

Tested on **Ubuntu** (24.04+), **Debian** (12/13), and **macOS** (Apple Silicon & Intel, Bash 3.2+ and Zsh).

By default, all tools are installed inside the repository directory (no `sudo` required unless installing missing system packages or explicitly passing a non-writable `--prefix`).

## Supported Tools

- [ffmpeg](https://ffmpeg.org/) — static codec builds from source (`x264`, `x265`, `libvpx`, `fdk-aac`, `opus`, `aom`, `SVT-AV1`, `dav1d`, `vmaf`, `rav1e`, `libbluray`, `srt`, `libplacebo`, `libjxl`, `lame`, `nv-codec-headers`) or system libraries
- [cosmocc](https://github.com/jart/cosmopolitan) — Cosmopolitan C/C++ compiler
- [rav1e](https://github.com/xiph/rav1e) — AV1 encoder CLI and C-ABI library (`-cinstall`, automatically built for `ffmpeg` when `--enable-librav1e` is set)
- [nasm](https://www.nasm.us/) — Netwide Assembler (automatically built for `ffmpeg`/`rav1e` on x86/x86_64 when needed)
- [aria2](https://github.com/VermiIIi0n/aria2-unlimited) — `aria2-unlimited` fork built with OpenSSL, SFTP, c-ares, SQLite, and Metalink support
- [hashcat](https://github.com/hashcat/hashcat) — password recovery utility
- [john](https://github.com/openwall/john) — John the Ripper (jumbo)

## Usage

### Install all enabled tools

```sh
./scripts/install.sh
```

On first run, `scripts/setup.sh` and `scripts/env.sh` are copied to the repository root so you can customize enabled tools and options in `setup.sh` without dirtying git.

### Install specific tools

```sh
./scripts/install.sh nasm cosmocc
# or run any script directly:
./scripts/ffmpeg.sh -source-only --enable-libx264 --enable-libopus
./scripts/hashcat.sh --prefix="$HOME/.local"
```

### Common flags

All scripts support:

- `-dry` / `--dry-run`: Print commands without executing them
- `-quiet` / `--quiet`: Suppress build output (prints the last 50 lines if a command fails)
- `--prefix=DIR`: Override the install prefix (`nasm`, `cosmocc`, `rav1e -cinstall`, `aria2`, `hashcat`, `john`)

### Shell Environment (`env.sh`)

Add the following line to your `~/.bashrc` or `~/.zshrc` to automatically add installed tools to `PATH` (without duplicates):

```sh
source /path/to/tools-from-sauce/scripts/env.sh
```

`scripts/env.sh` works in `bash`, `zsh`, `ksh`, and POSIX `sh`, whether sourced from `scripts/env.sh` or the root `env.sh`.

## Testing

Run the local test suite (syntax checks, unit tests, multi-shell `env.sh` tests, and dry-run integration tests):

```sh
./tests/run_tests.sh
```
