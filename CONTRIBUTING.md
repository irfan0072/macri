# Contributing to Macri

Thank you for helping improve this macOS screen recorder. For an idea, start with a [feature request](https://github.com/irfan0072/macri/issues/new?template=feature.md). For a security or privacy concern, follow [SECURITY.md](SECURITY.md).

## Send a change

1. Fork [irfan0072/macri](https://github.com/irfan0072/macri) on GitHub. Clone your fork and create a branch for one change.
2. Run `bash scripts/build.sh` on macOS 15 or later with Xcode 16 or later. This snapshot builds `dist/Macru.app`.
3. Run `bash scripts/test.sh` with FFmpeg on PATH for editing or export changes. See [QA.md](QA.md) for additional checks. Capture tests can use real hardware. Use a disposable test window and keep private recordings off GitHub.
4. Review your diff. Leave out recordings, projects, personal paths, credentials and build products. Push to your fork and open a pull request against `irfan0072/macri:main`.
5. Explain the behavior before and after your change, the macOS version you tested, and any limits. Respond to review on the same branch.

The owner reviews contributions. Opening a pull request does not grant write access. Only maintainers can merge, and the owner may decline a proposal. Changes to permissions, recording, dependencies or release scripts need a clear explanation of their impact.

## Contribution terms

Submit only work you have the right to share. By contributing, you offer your contribution under the [PolyForm Noncommercial License 1.0.0](LICENSE). You retain copyright in your work. Identify third-party material and its license before including it. Do not submit proprietary assets, recordings of other people or code copied from closed-source software.

Be respectful. Discuss the change and provide reproducible examples.
