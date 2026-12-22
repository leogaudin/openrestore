# Contributing to OpenRestore

You need an Apple silicon Mac, Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
git clone https://github.com/leogaudin/openrestore.git
cd openrestore
make project   # then open App/OpenRestore.xcodeproj
```

## A change is done when `make ci` passes

It checks the store listing, runs the package's tests and builds the app, as GitHub does. Logic belongs in
`OpenRestoreKit`, with tests; the app in `App` is views and wiring.

The tests that compare the models with their reference implementations need weights and reference files, so they are
skipped unless their environment variables are set (see the `ReferenceTests.swift` files). Say so in the pull request
if you change how a model computes and could not run them.

## Before you open a pull request

Use [Conventional Commits](https://www.conventionalcommits.org/) (`feat:`, `fix:`, `docs:`, `refactor:`, `chore:`,
`ci:`, `test:`), scoped where it helps. Only add pictures that are in the public domain or that you may license, with
their source.

Be decent to other people in issues and pull requests.

## Contributor License Agreement

Contributions are published under [AGPL-3.0-only](LICENSE), and also need the [CLA](CLA.md): you keep your
copyright, and the maintainer may additionally distribute your code under other terms. That is what lets the app ship
on the App Store, whose terms the AGPL does not allow. On your first pull request a bot asks you to accept it with one
comment; that covers all your later contributions.
