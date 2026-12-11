# Contributing

Issues and pull requests are welcome.

- Contributions are accepted under the MIT license (see `LICENSE`).
- Sign off each commit (`git commit -s`) to confirm you wrote it and can contribute it under MIT
  ([Developer Certificate of Origin](https://developercertificate.org/)).
- Read `AGENTS.md` for how to build and test. Run `ctest` before opening a pull request.
- A new reading for another operating system goes in that system's collector; see `docs/COLLECTORS.md`.
- After changing `collectors/Cargo.lock`, run `packaging/third-party-notices.py` and commit `THIRD-PARTY-NOTICES.md`.
