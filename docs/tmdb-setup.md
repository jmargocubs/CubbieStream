# TMDB trending setup (private IPA)

Home's two numbered rows ("Top 15 Trending Movies" and "Top 15 Trending Series") use TMDB's weekly
trending lists. They need a TMDB **API Read Access Token**, baked into the IPA at build time.

## One-time setup

1. Create a free TMDB account at <https://www.themoviedb.org> and request API access under
   *Settings → API* (use a desktop browser). Personal, non-commercial use is free.
2. Copy the **API Read Access Token** (the long value starting `eyJ`), not the short API key.
3. In the repository, create your local credential file from the template:

   ```sh
   cp Config/Secrets.xcconfig.template Config/Secrets.xcconfig
   ```

4. Open `Config/Secrets.xcconfig` and replace the placeholder, unquoted, on one line, with no
   trailing comment:

   ```
   TMDB_READ_ACCESS_TOKEN = eyJ...your long token...
   ```

5. Confirm Git will never track it (this must print the path):

   ```sh
   git check-ignore Config/Secrets.xcconfig
   ```

6. Build as usual: `./scripts/build-ipa.sh`.

## What the build does

- `scripts/build-ipa.sh` checks the file **before** compiling. It stops with a clear error if
  `Config/Secrets.xcconfig` is missing, the token is empty, still the placeholder, too short, or
  contains `//` (xcconfig treats that as a comment). It never prints the token.
- Build output is filtered so the token cannot appear in a log.
- After building, the script checks that the app's `Info.plist` really contains the configured
  token, so a mis-wired build cannot ship silently.
- Debug builds and `build-diagnostic-ipa.sh` do not require the token. Without one, Kyro makes no
  TMDB requests and the trending rows are simply absent.

## Security notes

- `Config/Secrets.xcconfig` is gitignored. Only `Config/Kyro.xcconfig` and
  `Config/Secrets.xcconfig.template` are committed, and neither contains a credential.
- **Treat the token as extractable.** Anyone who has the IPA can read it from the app bundle. This
  is acceptable for a private, sideloaded build. If the token leaks, revoke it in your TMDB account
  settings and create a new one. Never publish the IPA.
- The token is sent only as `Authorization: Bearer` to `api.themoviedb.org`. Redirects are refused,
  and errors never include request details.
- TMDB images load from `image.tmdb.org` through a separate loader that never carries the Silo token.

## Terms to remember

- Attribution: Settings → About shows TMDB's required notice.
- TMDB data may not be cached longer than six months. Kyro keeps trending lists for at most seven days.
- Revenue-generating use of TMDB requires a separate written agreement with TMDB.
