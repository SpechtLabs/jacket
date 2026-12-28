# Contributing to jacket

The most useful thing you can send is a report from a real iPod: the model, what `jacket-cli verify` prints, and whether a sync played. Leave out the GUID, since it's the serial number.

## Set up

You need macOS 26 and Xcode 27. [mise](https://mise.jdx.dev/) brings the rest.

```shell
swift build
swift test
```

## Tasks

| Task | What it does |
| ---- | ------------ |
| `mise run test` | Unit tests and a sample of the interruption tests |
| `mise run test:all` | Every interruption point, and the comparison with libgpod. Needs Docker |
| `mise run package` | Builds the app and the disk image into `dist/` |
| `mise run lint` | Checks scripts and workflows |
| `mise run docs-dev` | The documentation with hot reload |

The tests make their own audio, databases and disk images. Please keep it that way: no real music, song titles or serial numbers in the repository.

## Where things are

| Target | Does |
| ------ | ---- |
| `PodDB` | Reads, writes and signs the iPod's databases |
| `PodDevice` | Finds iPods, backs up, decides whether writing is safe, writes files so that they survive a pulled cable |
| `Library` | Reads tags, lengths and covers |
| `Convert` | Turns FLAC into Apple Lossless, Opus and Vorbis into AAC |
| `PodSync` | Works out what to change, and changes it |
| `JacketModel` | Everything the app shows and does, without the window, and the demo |
| `JacketApp` | The window. The product is called `jacket` |
| `jacket-cli` | All of it on the command line |

There are no dependencies outside macOS. Please don't add one without talking about it first.

## Run the app without an iPod

```shell
swift run jacket --demo selection --appearance dark
```

The demo has invented music and an invented iPod. It looks for no real one and keeps nothing. Every state of the window is a scene; `Sources/JacketModel/Demo.swift` lists them. The pictures in the README and the documentation come from there, never from a real library.

## Pull requests

They're squash-merged, and the title becomes the commit. It follows [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/), from which release-please makes versions and the changelog. Renovate merges its own pull requests once **CI passed** is green.

## Releases

Merging release-please's pull request tags the version, and the release workflow adds the disk image.

To have it signed and notarized, the repository needs six secrets. They require a membership in the [Apple Developer Program](https://developer.apple.com/programs/).

| Secret | Where it comes from |
| ------ | ------------------- |
| `DEVELOPER_ID_P12` | Xcode > Settings > Accounts > Manage Certificates > **+** > *Developer ID Application*. Export it with a password, then `base64 -i certificate.p12` |
| `DEVELOPER_ID_P12_PASSWORD` | That password |
| `DEVELOPER_ID_NAME` | The certificate's full name, `Developer ID Application: … (…)` |
| `NOTARY_KEY` | App Store Connect > Users and Access > Integrations > a team key with the role *Developer*. The text of the `.p8` file |
| `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID` | Shown next to that key |

Without them the disk image is published all the same, and macOS asks people to allow the app.
