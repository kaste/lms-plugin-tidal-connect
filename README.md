# TIDAL Connect for Lyrion Music Server (experimental)

In **Settings → Manage Plugins → TIDAL Connect → Settings**, paste your authorized TIDAL Connect device PEM (certificate chain and matching unencrypted private key), then **Apply**. Connected players are enabled by default; uncheck any you don't want advertised. Choose a player in the TIDAL app on the same LAN. The regular LMS TIDAL plugin must already be signed in and able to play tracks.

Everything runs inside LMS in Perl. No companion service, Python, Avahi, client ID, or address configuration. The plugin binds receivers on LMS's advertised IPv4 LAN interface. Discovery uses UDP 5353; each player has a separate TLS port. Use only on a trusted LAN: the certificate identifies the receiver to the app, not the phone's user to LMS.

The certificate is not supplied. A TIDAL login or self-signed certificate is not a substitute. Import over a trusted connection; the settings page disables the PEM field when LMS HTTP debug logging is enabled. The PEM is saved separately from plugin preferences in the LMS prefs directory (owner-only on Unix). Blank means keep; Remove and Apply deletes it. A bad replacement leaves the previous certificate intact.

## Installing a development copy

Copy the root `*.pm` files, `install.xml`, `strings.txt`, and `HTML/` to `TIDALConnect/` under an LMS plugin directory (see **Settings → Information**). Restart LMS. There is no public plugin repository yet.

## Playback scope

Casting replaces the player's playlist. LMS streams the tracks with the account and quality configured for the player, not the account credential from the phone. The receiver supports local and cloud queue windows, play/pause, stop, seek, volume/mute, skipping and selection within the window, and reports LMS playback changes to the controller.

One connected controller per player. Queues currently cover one window (up to 20 items either side); window extension, later cloud queue edits, dynamic shuffle/repeat, video, and cloud token renewal are not implemented. This is an independent implementation, not a certified integration. Interoperability with the production TIDAL app still needs testing with an authorized device certificate.

Wire reference: [tidal-connect-ng](https://github.com/resurekto/tidal-connect-ng/tree/5362681) (0BSD).
