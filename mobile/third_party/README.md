# Android arm64 dependency shims

MMDB Vision's supported Android artifact targets `arm64-v8a`. The upstream
`sherpa_onnx` Flutter package declares separate native plugin packages for
arm64, 32-bit ARM, x86 and x86_64 as mandatory transitive dependencies. Flutter
therefore builds every native runtime even when the APK targets arm64 only.

The three packages in this directory are intentionally empty dependency
overrides for the unsupported Android ABIs. The official
`sherpa_onnx_android_arm64` 2.0.1 package is not overridden and supplies the
actual runtime. This avoids copying unused native libraries, reduces build
scratch space and makes the resulting ABI support explicit.
