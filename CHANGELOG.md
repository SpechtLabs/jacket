# Changelog

## [0.1.4](https://github.com/SpechtLabs/jacket/compare/v0.1.3...v0.1.4) (2027-01-01)


### Bug Fixes

* leave other people's playlists out of the Navidrome library ([#26](https://github.com/SpechtLabs/jacket/issues/26)) ([4a7b4df](https://github.com/SpechtLabs/jacket/commit/4a7b4df571792dbcf7da2893c03aaad9a77661f4))

## [0.1.3](https://github.com/SpechtLabs/jacket/compare/v0.1.2...v0.1.3) (2026-12-31)


### Features

* sync from Navidrome, with playlists, favorites and plays ([#23](https://github.com/SpechtLabs/jacket/issues/23)) ([662f65f](https://github.com/SpechtLabs/jacket/commit/662f65fe30806a09f7a8ca2824057357d29053e3))

## [0.1.2](https://github.com/SpechtLabs/jacket/compare/v0.1.1...v0.1.2) (2026-12-30)


### Features

* sync when an iPod is connected ([#20](https://github.com/SpechtLabs/jacket/issues/20)) ([e7a54bd](https://github.com/SpechtLabs/jacket/commit/e7a54bdd8aaf0ac1de0c8a0b4f4f54794bac67da))

## [0.1.1](https://github.com/SpechtLabs/jacket/compare/v0.1.0...v0.1.1) (2026-12-29)


### Features

* keep songs on the iPod that already sound the same ([#17](https://github.com/SpechtLabs/jacket/issues/17)) ([aa83109](https://github.com/SpechtLabs/jacket/commit/aa8310956ea4303aac693d0b250152c6d5fad773))

## 0.1.0 (2026-12-29)


### Features

* **cli:** add crate-cli, interop tests with libgpod and documentation ([33147a2](https://github.com/SpechtLabs/jacket/commit/33147a2661391ab3ceb5e18c0a914c5ec5c6bb09))
* **convert:** make Apple Lossless and AAC files for the iPod ([c4e2e7d](https://github.com/SpechtLabs/jacket/commit/c4e2e7d8f24a5fd0e2e8ffba86dbd567d2814669))
* install jacket with Homebrew ([#15](https://github.com/SpechtLabs/jacket/issues/15)) ([895406e](https://github.com/SpechtLabs/jacket/commit/895406ed250702f9079b7d419f4f55f90ba3307e))
* **library:** read tags, lengths and covers from a folder tree ([19f5238](https://github.com/SpechtLabs/jacket/commit/19f5238a9fe6a8d3802677ee490f2cc5bba0548b))
* more iPods, diagnostics, and drawings of the real thing ([#10](https://github.com/SpechtLabs/jacket/issues/10)) ([d358ba9](https://github.com/SpechtLabs/jacket/commit/d358ba9d0d35144dfafc463884b00bbbfd3012f1))
* **poddb:** read, write and sign the iPod's databases ([295e3f6](https://github.com/SpechtLabs/jacket/commit/295e3f67212857754f3b7499562adc06f93a9e90))
* **poddevice:** find iPods, check signatures, back up and eject ([c85c560](https://github.com/SpechtLabs/jacket/commit/c85c56055f40c6fab8a58e0294a1b8f98669dd4d))
* **podsync:** plan and carry out syncs that survive interruptions ([7a1ce5b](https://github.com/SpechtLabs/jacket/commit/7a1ce5b39c4ab64b0c5eebf00609198bc3580e28))
* select everything or nothing above the list, and draw the cable behind the iPod ([#13](https://github.com/SpechtLabs/jacket/issues/13)) ([2a1649d](https://github.com/SpechtLabs/jacket/commit/2a1649d376ad27b5d8633484e5f58069c506f9ea))
* the app, and a disk image to install it ([#2](https://github.com/SpechtLabs/jacket/issues/2)) ([83d8cdb](https://github.com/SpechtLabs/jacket/commit/83d8cdbc4a4249eb0ab9d39f0a722cc1c361341a))


### Bug Fixes

* never take an unreadable iPod for an empty one ([#12](https://github.com/SpechtLabs/jacket/issues/12)) ([a3ec00b](https://github.com/SpechtLabs/jacket/commit/a3ec00becb5df60173868d9c013bab44f99587cd))


### Performance Improvements

* **podsync:** return the encoders' memory after each track ([ce23a54](https://github.com/SpechtLabs/jacket/commit/ce23a547936731cbda06d5783b53225595f1498b))
