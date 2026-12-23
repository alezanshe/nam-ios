# Third-party notices and release review

| Component | Pinned source | License/source notice |
| --- | --- | --- |
| NeuralAmpModelerCore | https://github.com/sdatkinson/NeuralAmpModelerCore/tree/98e6836298529c130241c3a54fc990a2c841f3ec | MIT, upstream LICENSE |
| AudioDSPTools | https://github.com/sdatkinson/AudioDSPTools/tree/0827c6c2fc0deced568536142ea86f189e0b98a1 | upstream LICENSE |
| Eigen | https://gitlab.com/libeigen/eigen/-/tree/bc3b39870ecb690a623a3f49149a358b95c5781d | upstream COPYING files; review actual translation units and FFT backend |
| JSON for Modern C++ | https://github.com/nlohmann/json/tree/v3.12.0 | MIT, vendored header; exact version license copied here |

The Xcode build copies original upstream notices and the vendored JSON license into the app's ThirdPartyNotices directory. This is attribution preparation, not a declaration that all distribution obligations are satisfied. Before App Store or other binary distribution, verify the actual linked implementation, applicable Eigen/FFT notices and source availability obligations. Pick a license for NAM iOS separately; the public repository itself is not a license grant. Users are responsible for permission to use their imported NAM and IR assets. The tests use fixtures directly from the pinned upstream checkout; they are not bundled in the app.
