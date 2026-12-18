# Third-party notices

## LAME 3.100 MP3 encoder

Resonate includes the encoder portion of **LAME 3.100** as a separate Android shared library (`liblame_mp3.so`), loaded by Resonate's JNI bridge (`liblame_jni.so`). The MPGLIB decoder source is excluded from this build.

- Project: https://lame.sourceforge.io/
- Upstream project site referenced by LAME's distribution notice: http://www.mp3dev.org/
- License: GNU Library General Public License, version 2 (LGPL-2.0); see [the complete license](third_party/licenses/LAME-COPYING).
- Corresponding upstream source archive: https://deb.debian.org/debian/pool/main/l/lame/lame_3.100.orig.tar.gz
- SHA-256: `ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e`
- Build recipe and Resonate JNI integration: `android/app/src/main/cpp/CMakeLists.txt`, `android/app/src/main/cpp/lame_config/`, and `android/app/src/main/cpp/lame_jni.cpp`.

The LAME source archive is fetched by CMake using the pinned SHA-256 above. Resonate keeps LAME in a separately packaged shared object so the library can be replaced independently of the JNI bridge. The LAME source and this build recipe are available from the Resonate source repository.

LAME's upstream distribution notice requests acknowledgment and recommends linking to the LAME project site. LAME's README also discusses possible patent claims in some jurisdictions. This notice is not a patent clearance opinion; distribution owners should assess applicable patent and licensing requirements in their target jurisdictions.

Resonate does not claim ownership of LAME. Its own license does not replace or override the third-party license above.
