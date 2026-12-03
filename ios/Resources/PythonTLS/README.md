# Embedded Python trust roots

The bundled `cacert.pem` and `LICENSE` are unmodified files from
[certifi 2026.11.20](https://pypi.org/project/certifi/2026.11.20/).
Wheel SHA-256: `7422df25243767b9877031a2248cb14d09ddac9beee846f4cef3d5c9191d488f`.
PEM SHA-256: `bb92c6ac31c92f4f553bffd6bf093db02c858c23e111b0b4df9bafa3fdbe00d1`.

Xcode copies the PEM and its license into the optional Python framework.
The embedded interpreter uses it as the default OpenSSL trust file when
no explicit SSL_CERT_FILE is set. This is Mozilla's public trust store;
it does not import private trust anchors from the iOS Keychain. When
updating the upstream bundle, refresh the license, recorded hashes,
and the IPA verifier pin in the same change.
