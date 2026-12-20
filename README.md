# OpenMarks for Mac

**0.5.24-dev · Apple silicon development preview**

Import, organize, search and export bookmarks in a local library. This is the standalone Mac app. The [Obsidian plugin](https://github.com/ExploitedBlackDuck/OpenMarks) has its own repository.

Use disposable test data and keep separate backups. This repository contains development source. The builds use local ad hoc signatures.

## Build and test

Use an Apple silicon Mac with macOS 26, Xcode command line tools, a Rust toolchain with edition 2024 support, Python 3 and Node.js.

```sh
cargo test --locked --offline
sh mac/build.sh
```

Look in `target/` for the Mac build. Read the [guide](Guide.md) and [threat model](THREAT-MODEL.md) before testing.
