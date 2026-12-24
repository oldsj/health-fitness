# Health and fitness app

An iPhone and Apple Watch app that picks today's workout from your recent training, sleep and any sore spots, and says why. The rules run on the devices. A small Cloudflare Worker will only sync and back up.

It is at an early stage, and there is nothing to install yet. Every example here is invented. It is not medical advice.

| Folder | What it holds |
|---|---|
| `packages/Core` | The rules, in pure Swift |
| `packages/Store` | The database, with GRDB |
| `apple/` | The phone and watch apps |
| `server/` | The Worker, in TypeScript |
| `vectors/`, `schemas/` | Invented test cases and record formats, shared by both languages |
| `docs/` | [The plan](docs/plan.md), rules, architecture and screens |

## Build

You need a Mac with Swift 6.4 or later and Node 24 or later. Xcode is needed only for the apps.

```sh
brew install gitleaks actionlint shellcheck xcodegen
make setup
make check
```

`make setup` also installs a pre-push hook that refuses personal data. It needs your own list of private words, one per line, in `~/.config/health-fitness/private-words.txt`.

To build the apps, copy `apple/Config/Local.xcconfig.example` to `Local.xcconfig`, put your team ID and bundle prefix in it, and run `make project`. `make build-apps` builds them unsigned for the simulator, which needs no team.

## Security

[docs/SECURITY.md](docs/SECURITY.md) says what the project protects, what it accepts, and how to report a problem privately.

## License

Source-available under the [Business Source License 1.1](LICENSE). You may use, modify and self-host it, including for your own household, family, school or organization. You may not offer it to others as a hosted or managed service. Each version becomes available under the Apache License 2.0 four years after it is published.
