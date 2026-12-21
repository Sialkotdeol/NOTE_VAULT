# Google Drive sync: one-time setup

NoteVault syncs your notes through your own Google Drive automatically, on Android, Windows and iPhone. Before that works, Google needs NoteVault registered once under your account. This takes about 15 minutes and is free.

**How it works**
- **Where notes go:** a hidden NoteVault folder in your Drive. Only NoteVault can see it, and it can't see any of your other files.
- **Encryption:** notes are encrypted with your passphrase before they leave the device, so Google only stores scrambled data.

## 1. Put the web version online (needed for iPhone)

1. Push this repository to GitHub first.
2. On GitHub, open **Sialkotdeol/NOTE_VAULT → Settings → Pages**.
3. Under **Build and deployment**, set **Source: Deploy from a branch**, **Branch: main**, folder **/ (root)**, then **Save**.
4. After a minute or two the app is live at **https://sialkotdeol.github.io/NOTE_VAULT/**.

## 2. Register NoteVault with Google

Sign in at <https://console.cloud.google.com> with the Google account whose Drive you want to use.

**Project**
1. Click the project picker at the top, then **New project**.
2. Name it `NoteVault` and click **Create**, then make sure it is selected.

**Turn on Drive**
1. Open **☰ → APIs & Services → Library**.
2. Search for **Google Drive API**, open it and click **Enable**.

**Consent screen**
1. Open **☰ → Google Auth Platform**, or **APIs & Services → OAuth consent screen**, and click **Get started**.
2. Enter:
   - **App name:** `NoteVault`
   - **Support email:** your email
   - **Audience:** **External**
   - **Contact email:** your email
3. Accept the policy and click **Create**.

**Permission**
1. Open **Data access → Add or remove scopes**.
2. Search for `drive.appdata` and tick **…/auth/drive.appdata**.
3. Click **Update**, then **Save**.

Google classes this permission as non-sensitive, so Google doesn't need to review the app.

**Branding** (Google requires this before publishing)
1. Open **Branding** and fill in:
   - **Application home page:** `https://sialkotdeol.github.io/NOTE_VAULT/`
   - **Application privacy policy link:** `https://sialkotdeol.github.io/NOTE_VAULT/privacy.html`
   - **Authorized domains:** `sialkotdeol.github.io`
2. Click **Save**.

**Publish**
1. Open **Audience** and click **Publish app**, then **Confirm**.
2. If you skip this, the app stays in "Testing" and Google signs you out of the Windows app every 7 days.

**Three clients:** open **Clients → Create client** three times.

| Application type | Name | Fill in |
|---|---|---|
| **Web application** | NoteVault web | **Authorized JavaScript origins:** `https://sialkotdeol.github.io`<br>**Authorized redirect URIs:** `https://sialkotdeol.github.io/NOTE_VAULT/` (with the slash at the end) |
| **Android** | NoteVault Android | **Package name:** `app.notevault.notevault`<br>**SHA-1:** `5A:81:B9:DF:3C:4F:5B:E1:ED:BF:17:51:78:EC:D7:BA:24:5E:BF:3C` |
| **Desktop app** | NoteVault Windows | nothing else |

After you create each one, Google shows its **Client ID**, which ends in `.apps.googleusercontent.com`. The Desktop app also shows a **Client secret**.

## 3. Send back two IDs and store one secret

1. **Send these two IDs to Claude:** the **Web** client ID and the **Desktop** client ID. Claude adds them to the app and rebuilds it. The Android client needs no ID, because Google recognises the app by its package name and SHA-1.
2. **Store the Desktop client secret on GitHub, not in chat or code:**
   1. Open **NOTE_VAULT → Settings → Secrets and variables → Actions → New repository secret**.
   2. Name it `GOOGLE_DESKTOP_CLIENT_SECRET`, paste the secret, and click **Add secret**.

## 4. Turn it on, on each device

Use the **same passphrase on every device**. If you forget it, the Drive copy can't be opened, but the notes already on your devices are safe.

**Android**
1. Install the new APK.
2. Open **Backup & Sync**, set **Provider: Google Drive (automatic)** and enter your passphrase.
3. Tap **Connect Google Drive** and choose your account.

**iPhone / iPad**
1. In **Safari**, open https://sialkotdeol.github.io/NOTE_VAULT/.
2. Tap **Share → Add to Home Screen**.
3. Open NoteVault from the Home Screen, then follow the same steps as on Android.

**Windows**
1. On GitHub, open **Actions → Build apps → Run workflow**.
2. When the run finishes, download **NoteVault-windows** from the bottom of the run page.
3. Unzip it, run `notevault.exe`, and follow the same steps as on Android. A browser tab opens for the Google sign-in.

From then on there's nothing to press:
- **When it syncs:** when the app opens, a few seconds after you edit, every minute while it's open, and when you switch away.
- **Same note edited on two devices:** the newest edit wins.
- **Deleted notes:** they stay deleted everywhere.

## Good to know

- **iPhone sign-in:** Google's sign-in on the web lasts one hour. After that, NoteVault renews it with a quick, invisible trip to Google while you're idle or when you reopen the app, then returns you to the same note.
- **Android signing key:** Google sign-in on Android only works for APKs signed with the key whose SHA-1 is above, which is the key the APK from this computer uses. An APK built by GitHub Actions has a different key. It needs its own Android client, with its own SHA-1.
- **To stop syncing:** use **Disconnect** in Backup & Sync. To remove NoteVault's access completely, go to https://myaccount.google.com/connections.
