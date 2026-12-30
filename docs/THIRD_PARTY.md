# Third-party code and binaries

Every piece of code or binary that DELOS for Apple did not write is listed here with its origin, version, license and,
for binaries, checksum (rule of [ENGINEERING_RULES.md](ENGINEERING_RULES.md)).

## Source code

| Component | Path | Origin | Version | License |
|---|---|---|---|---|
| delos-common-c, the DELOS streaming core (submodule; built as `CDelosCommon`) | `ThirdParty/delos-common-c` | [DELOS-STREAM/Delos-common-c](https://github.com/DELOS-STREAM/Delos-common-c) | `c54d2298c0717523a1c0967c82b85131ddf3aac0` (branch `fix/rtp-loss-counters`, one commit over `master` 8c20813: fills the video loss counters; not yet merged into the fork's master) | GPL-3.0 |
| ENet, fork for moonlight-common-c (submodule of delos-common-c) | `ThirdParty/delos-common-c/enet` | [cgutman/enet](https://github.com/cgutman/enet) | `98dbb897ac4a7208038e0782cddedf89dcf0723a` | MIT |
| nanors, Reed-Solomon FEC (submodule of delos-common-c) | `ThirdParty/delos-common-c/nanors` | [sleepybishop/nanors](https://github.com/sleepybishop/nanors) | `a9b1636f9c98dbfdd0daeaf6982ccd24d1c30f29` | MIT |
| libopus (submodule; built as `COpus`) | `ThirdParty/opus` | [xiph/opus](https://github.com/xiph/opus) | `v1.6.1`, `22244de5a79bd1d6d623c32e72bf1954b56235be` | BSD-3-Clause |
| libsecp256k1 (submodule; built as `CSecp256k1`, library core and ECDH module only, for the PlayStation session's ECDH) | `ThirdParty/secp256k1` | [bitcoin-core/secp256k1](https://github.com/bitcoin-core/secp256k1) | `v0.8.0`, `6e2c8bc4ecdc6e71dbe7a368f360d8d453ce435d` | MIT |
| libdatachannel, WebRTC's connection, RTP pass-through and data channels (submodule; built as `CDataChannel` without WebSocket, only for an XBOX stream) | `ThirdParty/libdatachannel` | [paullouisageneau/libdatachannel](https://github.com/paullouisageneau/libdatachannel) | `v0.25.0`, `af4d275e6a61ba3da7ed83dec8d2edb63f51a2bc`; SHA-256 of its `git archive` `20b4ae53281cd3915ebf8d4f6384ebea6f9dc5713eb64b1c6b11a3d40d2a23c0` (`tools/xbox/check_core.py`) | MPL-2.0 |
| libjuice, ICE (submodule of libdatachannel; built as `CJuice`) | `ThirdParty/libdatachannel/deps/libjuice` | [paullouisageneau/libjuice](https://github.com/paullouisageneau/libjuice) | `9924b454794e00237192c799b7d07d9c7b00af2e` | MPL-2.0 |
| libSRTP (submodule of libdatachannel; built as `CSrtp` with OpenSSL) | `ThirdParty/libdatachannel/deps/libsrtp` | [cisco/libsrtp](https://github.com/cisco/libsrtp) | `d33b8ffb1491a0b4b58a206889f09800cf7310ab` | BSD-3-Clause |
| usrsctp, SCTP (submodule of libdatachannel; built as `CUsrsctp`) | `ThirdParty/libdatachannel/deps/usrsctp` | [paullouisageneau/usrsctp](https://github.com/paullouisageneau/usrsctp) | `6a768c4618ca2442cfda21064075f84ff94c1863` | BSD-3-Clause |
| plog, headers of libdatachannel's logger, never switched on (submodule of libdatachannel) | `ThirdParty/libdatachannel/deps/plog` | [SergiusTheBest/plog](https://github.com/SergiusTheBest/plog) | `94899e0b926ac1b0f4750bfbd495167b4a6ae9ef` | MIT |

`ThirdParty/libdatachannel/deps/json` (about 200 MB of history) is not built. It stays because libdatachannel's own `.gitmodules` names it: only a
fork, or a clone command of our own in place of `--recurse-submodules`, could leave it out. MPL-2.0 files may be combined with GPL-3.0 code (MPL-2.0, 3.3);
no source of the MPL libraries is changed. Their licence texts and the addresses of their sources are in
`Packages/DelosKit/Sources/DelosXbox/Licenses/` and so in every app that links them (`tools/xbox/test_licenses.py` compares them).

## Derived code

| Code | Derived from | License |
|---|---|---|
| `tools/bench/pyrowave-idwt` (`IDWTShaders.swift`): the inverse wavelet transform kernel of the benchmark, ported from GLSL to Metal Shading Language | `shaders/idwt.comp` and `dwt_common.h` of [Themaister/pyrowave](https://github.com/Themaister/pyrowave) `186f0393b77f7755953b5ecde994bb1cec2e4155`, Copyright (c) 2025 Hans-Kristian Arntzen, as vendored by DELOS for Android | MIT; the notice is kept in the file |
| `RazerHaptics.swift`, `RazerHapticsStream.swift` (DelosInput): the Razer Kishi haptics frame layout, bit packer and device rules, ported 1:1 from DELOS for Android's `binding/input/razer/` | [Mokomis/rumblebridge](https://github.com/Mokomis/rumblebridge) `ee612c47cc88427c7e1931466b4f458371142d84` (`daemon/rumblebridged.c`, `frames.py`), Copyright (c) 2026 Mokomis | MIT; the notice is bundled as `Packages/DelosKit/Sources/DelosUI/Resources/Licenses/rumblebridge-MIT.txt` |

`tools/bench/moltenvk-probe/run.sh` downloads MoltenVK 1.4.2 (Apache-2.0) into a temporary directory, checks its SHA-256 and
deletes it; nothing of MoltenVK or of PyroWave's SPIR-V is stored in this repository.

## Fonts

From DELOS for Android (`app/src/main/res/font/`), where `tools/fonts/subset_fonts.py` makes them
from verified sources: the text fonts byte for byte, the icon fonts without the XBOX part's three glyphs; the licence files are next to them in `Packages/DelosKit/Sources/DelosUI/Resources/Licenses/`.
`tools/fonts/sync_symbols.py` writes both icon fonts, copies the notices and generates `Symbols.swift`, recording the exact Android source SHA-256.

| File (in `Packages/DelosKit/Sources/DelosUI/Resources/Fonts/`) | Source | Version | License | SHA-256 |
|---|---|---|---|---|
| `unbounded.ttf` | [google/fonts](https://github.com/google/fonts) `ofl/unbounded` | commit `e7db6ca603fd4862010383ff17ffd6cc4ffac1c0` | OFL-1.1 | `af82d541d5007a370b0fd6e05d573ae7214fb0b5c1ece3327c17ebd971bf19d1` |
| `figtree.ttf` | google/fonts `ofl/figtree` | same commit | OFL-1.1 | `723c2843a782299a5473cbbe9ad44b685fe0994d17a4b7dc75e4644ae695e962` |
| `unbounded.woff2`, `figtree.woff2` (phone key page) | DELOS for Android `app/src/main/assets/phone-key/`: the two fonts above, subset with fontTools (Latin, Latin Extended, Cyrillic; Unbounded instanced at weight 600) | same commit | OFL-1.1 | `9ebcc345c4bb853b06ace2953db0bf66d53b6dc77ae66ac1263420438f2ad11b`, `977a9a86c27e5d88b5bb1e24eb55ff4e4fcab25b4a0aecc27150a178f84f16ea` |
| `jetbrains_mono.ttf` (the statistics overlay's readings) | [google/fonts](https://github.com/google/fonts/tree/main/ofl/jetbrainsmono) `ofl/jetbrainsmono`, unmodified variable font, as in DELOS for Android | DELOS for Android `63ec36fb7` | OFL-1.1 (`JetBrainsMono-OFL.txt`) | `48715a42ec242c21e9f02692891e147d022299a52e48d5e413e1a942193ffeda` |
| `phosphor_regular.ttf` (subset with input glyphs) | [phosphor-icons/web](https://github.com/phosphor-icons/web), original input artwork | `v2.1.2` plus approved local SVGs | MIT base, OFL-1.1 lettering, CC0-1.0 brand paths | `718e949ca30b5ee4f6f03530e5649bcd98e930150c5aed96cc6cba53b1aa3b0d` |
| `phosphor_fill.ttf` (subset with input glyphs) | same sources | same versions | same component licences | `9ab19ed027cbc038040917990c907af1f861e5b6d0676fcad09afeee186e0bb2` |

The icon subsets add the approved Xbox, DualSense, DualShock 4, Joy-Con and Mac input controls
from Android's `tools/fonts/controller/` and `tools/fonts/mac/`. Figtree-derived lettering retains
its OFL notice; the component is not relicensed as MIT. Authentic Guide marks and the PlayStation logo of the start
screen's PlayStation tab (glyph `F153`, the same path scaled into the 256 grid) use
[Simple Icons 11.0.0](https://github.com/simple-icons/simple-icons/tree/11.0.0), with
`Simple-Icons-CC0.txt` bundled beside the other notices. CC0 does not waive trademark rights.
The source SHA-256 inventory remains in Android's `third_party/CHECKSUMS.sha256`.

The icon fonts include the approved PS5 console and PlayStation mark. Both files were imported from
`DELOS-android` integration commit `cd146fc184b0bc2a58f5c60344b2e9098651499f`; all 693 previously bundled character
mappings remain present (707 mappings in each updated font). The PlayStation mark remains a trademark of Sony
Interactive Entertainment Inc.; DELOS is an unofficial community app and is not affiliated with or endorsed by Sony.
The current files are DELOS-android `cee986d1e` (`tools/fonts/sync_symbols.py`), which adds the DELOS Pearl glyph
`DELOS_PEARL` at U+F158 (drawn for DELOS); each font has 711 character mappings.


## Sounds

The interface sounds in `Packages/DelosKit/Sources/DelosUI/Resources/Sounds/` are original synthesis for DELOS by
Meitoncz, released under the project license (GPL-3.0). Csound renders the chosen family at 48 kHz, 24-bit stereo;
there are no recordings or third-party audio. `tools/sounds/make_ui_sounds.py` and `csound_family.py` preserve the
source generator. The generator requires Python with NumPy and Csound (`brew install csound`), writes a comparison
gallery under `build/sound-gallery/`, and installs the selected takes in the sound resource directory.
`FeedbackTests.everyCueDecodesFourStereoTakes` checks that every cue decodes all four takes.

| File | SHA-256 |
|---|---|
| `ui_back.wav` | `7037a95d1a985104d27760ccf135853164597c181a6017d33d20a88156b9a6ce` |
| `ui_back_v2.wav` | `0d84bcb74f253a8a74e2f8063e9a761d9c2cafdd54d5850f422d768c444a6421` |
| `ui_back_v3.wav` | `233e06f1e4326237c37be06772af7107dd7d059af4ca04e5ed8ade5e292a00a7` |
| `ui_back_v4.wav` | `bb75ccbc3509926d0534c0d395fbeb7743670723c34b8ed7992c91347b74034f` |
| `ui_complete.wav` | `b7efa6713cfaf18c2ee85a4721a3be54105bb366dad06a59d82de000504a58e6` |
| `ui_complete_v2.wav` | `0f44b683bdbf77771142e29a5ba9c745e49c17f4c05a386136943bea76171649` |
| `ui_complete_v3.wav` | `dc6c0c5feb961e1d620596f1e51566e08cbd892e643450da889ec8973618a9a0` |
| `ui_complete_v4.wav` | `5324f8cd076319b9a589bdb98dd51b4a9eca0f2bf20a4f3ccf2162be38b69948` |
| `ui_error.wav` | `3ce7cd8113fe1f8814eb333e9d25f927eb8e7af53f5d9168bb3ff8693920d4dd` |
| `ui_error_v2.wav` | `27c8da9cbe67001f19c34cb8d2dec53cd256125e0fdd1898a29daa399cd0b751` |
| `ui_error_v3.wav` | `d5f52db6b7b6612c08337d893078227a2ab4bffe7a19c33bca372e0735021ba1` |
| `ui_error_v4.wav` | `0b9566d797b328224cd10ac500449fee6fca0813ed17de7d7e4160c9d1823bf5` |
| `ui_menu_close.wav` | `c0d3ea19145c726acde34a8ae14c0898035b34c63e5d99f5ec49829b9ba75340` |
| `ui_menu_close_v2.wav` | `bb746e5557f94c6cecec503de61b813214c832fe3a74a5c309d44c56d6c08006` |
| `ui_menu_close_v3.wav` | `1e03c1d5efea044d4ac66464345fec660c7b46a0d56a06d5fd82057ef5d7f529` |
| `ui_menu_close_v4.wav` | `aca6432518f9d7ca4ce83b7684f2770246cc356ee3e8e6785f3dd02b92d48f06` |
| `ui_menu_open.wav` | `77dcf0adc4a95c04264c8470c54d08a986206e33b6c9e36b3791f856aca55692` |
| `ui_menu_open_v2.wav` | `66adf4a8bc5f8cf0b332faa325ad620407f6b0083ac655d77acdecbe795bc4b7` |
| `ui_menu_open_v3.wav` | `7e5601d973ca2592221e590a510498dda532c69656be8fd37955d61a77bb50ac` |
| `ui_menu_open_v4.wav` | `05135a6f59d5f6b350170cd41d98447a8f5277aecda795f89c2e03838be181ad` |
| `ui_move.wav` | `5609fb4f6221f768b11e76bd15389176c07859221d4249648818c5fae23c1052` |
| `ui_move_v2.wav` | `7f073da6d6f57e00dc33d7f93097bd1befbffdfd51748eaa3a055d8fe1cb7ee0` |
| `ui_move_v3.wav` | `01772dcea2af19dae6c67f129afc306bf756429c606ec8f7af175d91ce0fb4fa` |
| `ui_move_v4.wav` | `a4b773d5c03feeb2ae198cff1db095abc2703fe4fe925ac714df65ca00c3b6f3` |
| `ui_open.wav` | `cd6fb9d3b2200ca276ff5475c21d0cee8bd63e36dd668359c540f0fd07268a8a` |
| `ui_open_v2.wav` | `58dfe2e2c00358df97ac8bad2b20252e67bdfd951966050c855ae71bc7813a93` |
| `ui_open_v3.wav` | `dd7595c33b876c89240762614513491f1538dea00f4f14cb2209133ff72be9e0` |
| `ui_open_v4.wav` | `7813a55e650b636a4ce469aef5150c3a0d999f2df71ccc877e4ee504bc904fd1` |
| `ui_pad_connect.wav` | `b873b6500897d8dda284acacd61c37d0ac94863d210fcf5f998c24c6063bb523` |
| `ui_pad_connect_v2.wav` | `1b0e7e75a882cd00b3da421076adcc7c3cbd11434eefdc31f38517054e7dcff7` |
| `ui_pad_connect_v3.wav` | `73603a258222fc8b8dfbfea5506869333318dd1f4b8782286305fb3f65710a87` |
| `ui_pad_connect_v4.wav` | `745b16a51fa06194f253949825c99c2929e95390590b31708eb3e87866f123a2` |
| `ui_pad_disconnect.wav` | `bde8b166c65dda38f29b0e1c03bcd8b617fae9347abff0bc7632ecfd1b22ecf5` |
| `ui_pad_disconnect_v2.wav` | `8178c05b0244e993056db9a28869a83f1bbd5af0e668b94d7b009f6bee2d54d5` |
| `ui_pad_disconnect_v3.wav` | `6a9cce185a3c35f6864f19a5061a8a5bc40036a55133be5477b7a912fdb2df3b` |
| `ui_pad_disconnect_v4.wav` | `a99ad4d050c0bf102f6307f7e52bde84cdc4cbfde1c5eb345d0fb824e575b9a8` |
| `ui_select.wav` | `fc972bc5504cceae58fd60185d04f2bbce635ea0bbc7cbc97cfe0fad876113be` |
| `ui_select_v2.wav` | `1ec0f49e79e5ecd9974e69b0f50d12020851d5856af3ad98e6c6e8c059a71a14` |
| `ui_select_v3.wav` | `46c7f7d04c748d674ffa15f1332b31e85a1c0146e12d369d7ad9c0037b1c158e` |
| `ui_select_v4.wav` | `e8120222e1d8c28bfbb02cda1168051e41330d5e94f1c9e368bec04bd7ca0c45` |
| `ui_step.wav` | `8fe1cb6542b805440366d73d50fc50ec86b491942f44e58b958b87fbae8f8f68` |
| `ui_step_v2.wav` | `4f74a85732eed4150d9fb54070ff601dbcd49b0495b7b820de218d98c03eb174` |
| `ui_step_v3.wav` | `1db3294a939da27c5fba75231aab0695f41678bdf921bc14b7e59d90d4deeabf` |
| `ui_step_v4.wav` | `fa476c60768313e1762b532f19905d975fb3113fa34d4bbc2da6e53dee12a2b2` |
| `ui_stream_end.wav` | `6283f95f8671325b2eaa59f7e166565541a8e3c5090cfbb15d7f6f04271a4db4` |
| `ui_stream_end_v2.wav` | `f10523ce351cbbad80a8889360db45ae673208aabf86d8fe916347b3166a51b1` |
| `ui_stream_end_v3.wav` | `e622cf2945e77371ec5cd45976d0a478558760fa18c1b4546d49d5c15344c935` |
| `ui_stream_end_v4.wav` | `7247ecc99fa4e67c6225f6668e02a76b5478479be4e6dc6af84341452d80c2e4` |
| `ui_stream_start.wav` | `de85b1f43bb63dfc769d8e60c0ab96bb47b995e484e3f3007ae418f4b152da2a` |
| `ui_stream_start_v2.wav` | `2b9fb343dcea4a279834dd558e4f9151c6ffd273301c3e32581690c63e5d38a7` |
| `ui_stream_start_v3.wav` | `91445acc28012826c5823c4680077724686ab68d5d5efd6b8c3b29a42bdceba6` |
| `ui_stream_start_v4.wav` | `07707e8a0e5f26b708647863585bbde6f2c6b79b85ec1a8b3b825b98445089b1` |
| `ui_tab.wav` | `7fb0e9b64b3d5de3c8d047f46ce7a13f03572c50a7adec186aab06aba0c5f82c` |
| `ui_tab_v2.wav` | `3f20b2d52452ca1357e8024d17cc76378e3f213715de1e429eff3a26ff8325b3` |
| `ui_tab_v3.wav` | `db26150ccdb978bcddda1882f1821db0be0ee52e053d7cae046906549c4ec742` |
| `ui_tab_v4.wav` | `7ffa867f946d151e7e4850192fd2fa683fa5411157dfad9489293fb47f75a488` |
| `ui_toast_info.wav` | `1981a2ee717cd185136bb41f5d52f9b8ff31e3bdd00a568363878342ee56ad9b` |
| `ui_toast_info_v2.wav` | `b2e25fedfe5b1db5fe36d51656a29fad2b539eb080e524542de00897ff3d2039` |
| `ui_toast_info_v3.wav` | `5fce7da391fca8937c546b6ba11c1ad5bbcfdf71f0f143827aa730e0097d7b46` |
| `ui_toast_info_v4.wav` | `898b104a33c92e89c349362dd19923e41b6f1374296623531a6079d83a38cc95` |
| `ui_toast_success.wav` | `f4abd4c29b9123511893b36cb9a969eb4cbf245ac27bb1ccffa3317e0656c8ed` |
| `ui_toast_success_v2.wav` | `2ac343d093351ac3ef013c7ad8bbe77bef3c7904a40a61a64804926870a4ede9` |
| `ui_toast_success_v3.wav` | `ca64147b158b4328cf5685555039d2cb1014b76fca5d0ebea00651e30d1ca40f` |
| `ui_toast_success_v4.wav` | `2b6fae0fe4b9e1a0e788e11afd694d11415c051aac217ce30661340ce2b6b718` |
| `ui_toast_warning.wav` | `3a56c7ae352b71063da24cf3a294ee67aa7f56446be617c1ffd4ab787941e580` |
| `ui_toast_warning_v2.wav` | `f2f8741281c81a5bfad775b109d910e7ca0ce785b0062eed8ae4d5179ebe8348` |
| `ui_toast_warning_v3.wav` | `c2a8e8d2c6958da6cd6f14ad96368efb017ffbc02615f3fa709f371aeca106da` |
| `ui_toast_warning_v4.wav` | `4cd076c85949869af5a801a08c8cad71c7864090c18a2eef3250ec1aa34a1858` |
| `ui_toggle.wav` | `7b9d55722e8ba86436e432b23a9257a5a92eab83c064cdd80cbf5fbad78d1ed7` |
| `ui_toggle_v2.wav` | `b4c2d7081f1fa42f0ee8f0c09fb932fafbfb0846867ba03cc7c261be8ecbb9b2` |
| `ui_toggle_v3.wav` | `a025d69d664578b33e01d18d0aac997fb9a19a8fc0786f9824a97eafc4bc7c0c` |
| `ui_toggle_v4.wav` | `8fbb09581614c04bd60b56e0b8a7201b58b16e3206aac79dfe69d22bbac723d9` |
| `ui_undo.wav` | `ad6bdd37e5a2bbd90ff81c4ba7ef526c503130fc2bce7cb41ba4827f08367edf` |
| `ui_undo_v2.wav` | `cf769419863dbd69ac5452abf3795eaf7743da1813d5560621ae5fdfa12f9d21` |
| `ui_undo_v3.wav` | `8155c52bf301a3726a8409ec852c8d34ad34c90255605126d84bbb8d51f5f956` |
| `ui_undo_v4.wav` | `a4db58697a95cb840938f1171c5f36855e398905f9bb82f9497ebabd748741b2` |

The screenshot cue has four original DELOS synthesized takes, imported without conversion. Playback currently uses the
first take unless the interface-sound player supports take selection.

| File | SHA-256 |
|---|---|
| `ui_screenshot.wav` | `ca5e5e0021204914fffd2b106a4e6dca54098b2f62fa6e88f06ea9c08ec13333` |
| `ui_screenshot_v2.wav` | `c97e4a0e984b3312da9f3b4321f22dc5b1daedbc6ecab9d944e28b814bff1154` |
| `ui_screenshot_v3.wav` | `3de601415ca844661d75d14ea23ffda0c26fc361257a4a3d5cb81c9608e3b341` |
| `ui_screenshot_v4.wav` | `08435ce53cc9ebfd5db8760fc503c133843e09f9a771793e86b730e26c071064` |

### Welcome soundtrack

`Packages/DelosKit/Sources/DelosUI/Resources/Sounds/intro_fx.wav` is the original soundtrack made for DELOS by Meitoncz,
copied without conversion (48 kHz, 24-bit PCM). Original to DELOS, project license. See [CREDITS.md](CREDITS.md).

| File | SHA-256 |
|---|---|
| `intro_fx.wav` | `b1ba78bd7b0de44cc100fdb7159856c7185951c56ccebe9487e89d9c8fc6371d` |

## Test fixtures

Made by `tools/media/make_fixtures.sh` with FFmpeg 9.0.2 (libx264, libx265, SVT-AV1 4.3.0) from FFmpeg's built-in
`testsrc2` pattern: two frames of 64 × 64 per codec. The encoders are not bit-exact across versions, so the files are
kept with their checksums. Original to DELOS, project license.

| File (in `Packages/DelosKit/Tests/DelosMediaTests/Fixtures/`) | SHA-256 |
|---|---|
| `frames.h264` | `5ce19cb9470c4b3b04eac095b076b0d6432a441be45fefc785f6e78407550e56` |
| `frames.hevc` | `5dec7f31032adf7be32d92ae91615ca25900db8ecfc22f921558c1970c6dd6a1` |
| `frames.obu` | `af07a43a263e20c5514a74e2a66886b233eea5468bb9752df6cf22a2c654ec40` |
| `frames-10bit.obu` | `0601e1db7791b230c89745325a100dd4392c8645ccf99478c2e5acfd41d5f2ac` |

The light PlayStation background's reference picture, colors read from the approved prototype in a browser: a copy of DELOS for Android's
`shell-desktop/src/test/resources/ps-veil-prototype.txt` at `3824f14f3`. Original to DELOS, project license.

| File | SHA-256 |
|---|---|
| `Packages/DelosKit/Tests/DelosUITests/Fixtures/ps-veil-prototype.txt` | `1e78e63bbdbde25b6bbeab03561e5d660829d1ffa9e782a2e552d7c1e351a26d` |

PlayStation Remote Play: copies of DELOS for Android's files at `865db2ea2` (project license); the interoperability constants
were extracted from Sony's Remote Play client by third parties (owner decision 2026-11-21). `PsConstants.swift` is generated
from the constants file by `tools/ps/gen_constants.py`, which checks each table's checksum.

| File | SHA-256 |
|---|---|
| `Packages/DelosKit/Tests/DelosPlayStationTests/Fixtures/ps-remote-play-test-vectors.json` | `d6155537256905b98b5137f6d785997ecd4c2ddbbd795ff87fc5a018bf9001b8` |
| `docs/research/ps-remote-play-constants.md` | `cc181b8768452803e4a4b28c32a73b2a3f3d5e03cdadfa817b8ca03132010eef` |

## Avatars

The sixteen profile avatars and their badge colors in `Packages/DelosKit/Sources/DelosUI/Resources/Avatars/` are copied
byte for byte from DELOS for Android (`app/src/main/assets/avatars/`, last changed in commit `726693e0`). They were
made for DELOS with an image generator (gpt-image-2) and imported by Android's `tools/avatars/import.py`, which also
writes `avatars.json` (docs/gui/START_AND_HOME.md of DELOS for Android, "Profile avatars"). Original to DELOS, project
license.

| File | SHA-256 |
|---|---|
| `avatars.json` | `aaa653a43e96ee9ab2f0f31b5758944361d70c632e492c40d0c6c04d63c8c849` |
| `calm.webp` | `3afad9fde877b4e6f063a0058b60c905dee6daa01b2c960b9e265189652d421e` |
| `cat.webp` | `6ea41f27a13f7b87c64a3cdf515bc41fd5c6586e1bf18647bda9e0f0a112725d` |
| `dragon.webp` | `5cc719fc9791bdf654b796ca1e71d3f7183f7ed34c2ce2a991ccea846c5ae8b8` |
| `fox.webp` | `ce235917d1a204307161e349d535ccd03807264dee4583c610e5fdc65103dcd7` |
| `ghost.webp` | `f351fb9170f806663f98c1b64fce9ea0985d318448208207fd13ef63d8d7438c` |
| `hacker.webp` | `43dcf913641a2c600a9f59e3887c8feec73c250c00e774254071def60cdbd34e` |
| `knight.webp` | `f06bc34aa6897d1c2069ca35d5688a4c3801af4d41bf5889c8d258086c9b0778` |
| `owl.webp` | `6e02116ad7b3ab12125145897213c8ae5d41fc88fd6876b3409f25141dd56bc1` |
| `player.webp` | `3645227cff9cb95c3208051c4d316f6b7e5eee7b114a63843fbda073cba7c17a` |
| `racer.webp` | `142cc01e9d0b47fc9976a20c6290c897d6a12ba7f4765d1748c5a9ef925864b0` |
| `robot.webp` | `1b39100b8ead3f9b52636c75158366c7a8946f37bf1d821c520bddc780c9a260` |
| `sailor.webp` | `34dac01f10135b4ab6b8a6792d72b487ae38cc82caaa8211e786caf284af51b1` |
| `spark.webp` | `5a7bb3654c11d77ff942e88ecd8a6060d1c541e4637d294f0d39f5612be80bb0` |
| `voyager.webp` | `087d5e4b9c0f0a43cda1e677b6714789c783f1707aa0c9487ac4cff163d626cc` |
| `wizard.webp` | `e67bf9eeda7b75d86b88e6e61ff6254bd181cee8aee68fdbfb5b79730fe3ebb0` |
| `wolf.webp` | `2391c5bffa9aa0e26bd33addba8ecea90537f00d7fa45c2e4b1aa3f033dd9747` |

## Bundled artwork

The cover, wide cover and background of DELOS's own entries on a PC (Desktop, Remote Input, Remote Monitor, Steam Big
Picture) in `Packages/DelosKit/Sources/DelosUI/Artwork/<entry>/` are copied byte for byte from DELOS for Android
(`app/src/main/assets/artwork/`, last changed in commit `4a58b0b6`), without resizing or recompression. They are abstract
art made for DELOS (the covers and wide covers with the entry's name and icon, the backgrounds as island terraces
generated with an image generator, issue #81 of DELOS for Android); the entries' logo stays the rendered name. The files
are copied into the app as they are (`.copy("Artwork")` in `Package.swift`: `.process` would flatten the four folders of
the same file names). `cover-untitled.jpg` is the cover without its title for places too small to read it, made by DELOS for Android's
`tools/artwork/untitled.py` (commit `90a38546d`). Original to DELOS, project license.

| File | SHA-256 |
|---|---|
| `desktop/cover.jpg` | `9c94f172ce3a81b3632ca8e965bbf408668b65a9ea3a0d09d93b737aa7e6c696` |
| `desktop/cover-untitled.jpg` | `afb06b32a0d1631d4d5be89a815e623d1e25a1128889ecb15fe4cd1f3c626dc4` |
| `desktop/wide.jpg` | `fe6791e9b8390ee38efa0a0d078e8f25a4568527ddd3d026a40d5c417d828b8b` |
| `desktop/hero.jpg` | `bd73e5216a77c62c44aa8c89897d95ec4fcd2d17057cc0277eb9dd734ea12d24` |
| `remote-input/cover.jpg` | `8e08227fb3db35e8907199b05c9f2dbff01733926f4db1391bfae13deeb8186f` |
| `remote-input/cover-untitled.jpg` | `b481df1ed4944eb6b9464c5706b7040b29c870b4f22ed0b82f332925998b2cde` |
| `remote-input/wide.jpg` | `c62cb96c2f93523ef6b289ad68723d6ffd72795a2d01ccc3395642284b9f2a35` |
| `remote-input/hero.jpg` | `87f0a62c463dce6449014d0bf98dd63735bcff21ff476730a78a7ce031557203` |
| `remote-monitor/cover.jpg` | `6012a3fe4083937aec913eb3e54863f4c4c8cff1953582f829e3a98d42e5f8dc` |
| `remote-monitor/cover-untitled.jpg` | `2ef8356959e155f750627081e84798f7b1a316d67084d7ea67c9680522744469` |
| `remote-monitor/wide.jpg` | `6383dc3ced22760ecd4d0ecfc5724b639d766f7f71acf2c9937c314b7585a324` |
| `remote-monitor/hero.jpg` | `cf123578a04701f2b0f814a25daf4b9c1cba799d112a2b1b82f44012dbb65b11` |
| `steam-big-picture/cover.jpg` | `f1e958ff4b59b06e1544898f523109ef933576a575f12d2e5308a1a73c498a6d` |
| `steam-big-picture/cover-untitled.jpg` | `64b14582177a2bf42468763bdcd5b46849c335fb5092b26f4d4d9fe05265bf6d` |
| `steam-big-picture/wide.jpg` | `a45de44370bac2c9e87e8e7b178e3bc121eda70829db4f60656b420d070a56ac` |
| `steam-big-picture/hero.jpg` | `04b4f6837638e273a6ae9aae8a3eb7ec29843fa07eedfb5bc805b1674a181916` |
| `virtual-display/cover.jpg` | `5a3c4e5960cd1a721293de15c2d05582629940427ab459a556b4453abd081a5b` |
| `virtual-display/cover-untitled.jpg` | `9e31602e14c2e2dc731b92a626fdb187decd9af57955276adf5afaa8e1b19890` |
| `virtual-display/hero.jpg` | `fc8835b49309e8a984d2286137915d4dff165e0fab228f97b7c764b650bc8047` |
| `virtual-display/wide.jpg` | `51da164d5ef28a560c1a9d65d97c62fd8efb358c7920df702d490184134f8784` |
| `terminate/cover.jpg` | `8cd691b00501925f8a717e8fa4bdb5ec3de2f35ea76be01de95d1cd2649c082b` |
| `terminate/cover-untitled.jpg` | `559e3a14c2c8cc234ef6259468964dadb087037ddc64c07df222e6065e61c5ae` |
| `terminate/hero.jpg` | `68ea44b4181d4dbb9f0b534fd24612cb41c0c1f0971a988b5c8d2139cd5d34bb` |
| `terminate/wide.jpg` | `5eef99b5290a6c8d5ed66605dc169aeb544c06e6349a4efc7fc0f1db80f97336` |
| `resume/cover.jpg` | `2f1355c2fa26929b2d9de3146c26b57c6ef15945058e3bb62cc7f7b32e66f063` |
| `resume/cover-untitled.jpg` | `f059a8abb3876cbbc44094ef462047715feab66d20ee3d93e16b2a916bdc9809` |
| `resume/hero.jpg` | `34c92dd908878f6be33c0cb1bebf9ec4e9cd76db72a50607090ced90c39afedb` |
| `resume/wide.jpg` | `d7b57be5d5590042bfe614622bda627a029a4bdc91faf61645510bc06103893d` |
| `disconnect/cover.jpg` | `60b5deef05250530bb73d64dd053edf047160f5e7e18c6cdc4ed94f7e8e0ef9c` |
| `disconnect/cover-untitled.jpg` | `7f5b1634c647b22960941a8b78878d655f1c46e0744baa9ec9aac5e7bf885507` |
| `disconnect/hero.jpg` | `3f04a89b1d9863da8ef8b8517a90c68b569d1f19a85a221240f4020bfb973fe1` |
| `disconnect/wide.jpg` | `6e5f36cd05efa9670e8eafbae7d23038efba402902901f3055db64821cea38d2` |
| `playnite/cover.jpg` | `6a4fab1a5458725d5f34f92e0afb80350b69401b50972f58e77c5dd43d0eb9f4` |
| `playnite/cover-untitled.jpg` | `3672aae83893b64b7db119aa69401bc33536c4970cb4b0f47764b1e69b4bdc68` |
| `playnite/hero.jpg` | `855b91649b098a8164b8eef3c90a5877cd788b1337fd79237043a7974323730c` |
| `playnite/wide.jpg` | `ee61cfceac3d9b48daa3e2b1d7025a2be842083a245287adc94a1594383f7530` |
| `xbox/cover.jpg` | `bd0a5cdfd92add2aed57b263d65aea663af2baff223be2fb14d933d03a44419c` |
| `xbox/cover-untitled.jpg` | `79998edec55e844b1b89e28018d1d8f19880b0125cff6f4ccd0964f951e2a4b0` |
| `xbox/hero.jpg` | `0b3e832bb499771bebb01a5810a560a239082cf1965de8387e0c6c13ef3ea831` |
| `xbox/wide.jpg` | `aed9643d94f9c475b767ae22059009546cb0fe685cbd956704179216d3d74d19` |

Virtual Display, Terminate, Resume, Disconnect, Playnite and Xbox use the same local source,
`app/src/main/assets/artwork/`, copied without resizing or recompression.

## Game metadata services

The metadata data layer ports DELOS for Android's `GameMetadata`, policy and clients (project GPL-3.0).
IGDB, PCGamingWiki and Steam tags are requested through the private DELOS metadata Worker, never with embedded
provider credentials. HowLongToBeat is requested directly; its website is not an official public API and can change.
Provider content remains subject to each service's terms. No service response is embedded in the app.
The game overview's details come through the same Worker (`/v1/igdb/game-details`), Steam's trailers and screenshots
among them (the Worker reads the Steam store's appdetails). Those trailers (HLS, else MP4) stream and those screenshots
load directly from Steam's media servers (`*.steamstatic.com`) without credentials or cookies, the trailers in the
system's AVPlayer; those servers see the device's IP address. When Steam has no trailer or no screenshot, IGDB's take
their place: its screenshots and the covers of similar games outside the library load directly from IGDB's public image
server (`images.igdb.com`), without credentials: those servers see the device's IP address, as HowLongToBeat does.
The images are kept in a 150 MB cache under Caches/igdb-images. The app never opens a browser or the Steam app.

The HLTB search flow and payload derive from [howlongtobeatpy](https://github.com/ScrappyCocco/HowLongToBeat-PythonAPI)
1.0.24, `HTMLRequests.py`, commit `4275a452b9ccd230b7c2a82b8d1a5d851285eb14`, MIT, Copyright (c) 2018 Michele.
The complete MIT notice is retained in `MetadataHowLongToBeat.swift`. Offline metadata test fixtures cite the
corresponding Android client tests in their Swift test files.

## Swift packages

| Package | Origin | Version | Pin |
|---|---|---|---|
| OpenSSL-Package (binary OpenSSL for the C core) | [krzyzanowskim/OpenSSL-Package](https://github.com/krzyzanowskim/OpenSSL-Package) | 4.1.1000 (exact, `Packages/DelosKit/Package.swift`); OpenSSL 4.1.1 | revision `173c1571c0fc950f2e28ea69c7523073f28aace1`; [OpenSSL.xcframework.zip](https://github.com/krzyzanowskim/OpenSSL/releases/tag/4.1.1000) SHA-256 `ddd170787481af63534baaef56ed26839eccbb022d1eb8580dd9d2847fc5fcec`, verified by SwiftPM |

