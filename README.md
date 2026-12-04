# الملعب — تطبيق فلاتر

The Flutter version of the Al Malab app. It talks to the same site and the same database as the React Native app (`taha162/football`, folder `native/`), with the same Arabic texts.

## What's in this first slice

| Screen | What it does |
| --- | --- |
| Sign-in | One field for a WhatsApp number or an e-mail (the app tells which). Goes through the site (`/api/app/sign-in`), plus the second step for members who turned it on. |
| Home | The next match on a floodlit board counting down to kick-off, shortcuts, invitations (accept / decline), the member's coming matches, matches that suit them, venues in their city, their numbers. |
| Matches | The site's search (`search_matches`), with search by title or venue and more results loaded as you scroll. |
| Messages | Conversations (`my_conversations`), live, with search. |
| Chat | A conversation's latest messages, live; sending text; pictures as signed thumbnails (tap to see them whole). |
| My account | Name, picture, sign-out. |

Pages this slice doesn't have yet (a match, a venue, notifications…) say so plainly when tapped.

## How it's built

- `lib/core/`: where the site is (`SITE_URL`), the config the site hands out (`/api/app/config`, public values only), the session (`session.dart`), texts in the site's ICU format with Arabic's six plural forms (`texts.dart`), Baghdad time (`format.dart`), colours and fonts (`theme.dart`).
- `lib/data/`: the same queries as the React Native app (`repository.dart`), and their shapes (`models.dart`).
- `lib/ui/`: shared pieces: the glass tab bar, the match ticket, the scoreboard, the venue card, Phosphor icons (`icons.dart`, from the fonts in `assets/fonts/phosphor`).
- `lib/features/`: the screens.

State: Riverpod. Navigation: go_router. Database: supabase_flutter, under the database's own rules. No key or secret lives in the app.

## Run, check, build

```sh
flutter pub get
flutter analyze
flutter test
flutter run                                   # against the production site
flutter run --dart-define=SITE_URL=https://…  # against another one
```

GitHub Actions build an APK (`Android` workflow, with a check that it opens on an emulator) and an unsigned `.ipa` for sideloading (`iPhone` workflow).

The texts in `assets/texts/ar.json` are a copy of the site's `messages/ar.json` (via `native/src/lib/site-texts.json`): copy it again when the site's texts change.
