/// Google OAuth clients for Google Drive sync (see GOOGLE_DRIVE_SETUP.md).
///
/// Fill these in once, or pass them at build time with
/// `--dart-define=GOOGLE_WEB_CLIENT_ID=...` and friends.
/// The Android client needs no ID here: Google matches it by package name and
/// signing-key SHA-1, but it must exist in the same Google Cloud project.
library;

/// "Web application" client. Android sign-in also needs it (as serverClientId).
const googleWebClientId = String.fromEnvironment('GOOGLE_WEB_CLIENT_ID', defaultValue: '');

/// "Desktop app" client, used on Windows, macOS and Linux.
const googleDesktopClientId = String.fromEnvironment('GOOGLE_DESKTOP_CLIENT_ID', defaultValue: '');

/// Google issues a "secret" with desktop clients but treats it as public:
/// installed apps cannot keep secrets, so the PKCE check protects the sign-in.
/// It is still kept out of the repository: the GitHub build passes it in from
/// the GOOGLE_DESKTOP_CLIENT_SECRET Actions secret.
const googleDesktopClientSecret = String.fromEnvironment('GOOGLE_DESKTOP_CLIENT_SECRET', defaultValue: '');
