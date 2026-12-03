# Bins: storage bin tracker (v0.3)

An iPhone and iPad app (SwiftUI, iOS 17+) for tracking what's in each storage bin,
where each bin lives in the house, and how often it's used. Everyone in the household
shares the same bins. Data syncs through Google Firebase and works offline, catching up
when the device is back online.

## What it does

- **Household**: each person signs in with email and password. One person creates the household,
  and the others join with its 6-character invite code (open it with the people button at the top of the Bins tab, which has a Send invite button).
- **Bins tab**: every bin, sortable by *Recently used*, *Most used* (last 30 days) or *Bin ID*.
  A "Go to bin" box at the top: type the ID written on the box (`B12`, `b12`, or just `12`).
- **Bin screen**: large ID badge, location, contents with quick add, usage stats (last accessed,
  7 day, 30 day and all-time counts), an "I just opened this box" button, and access history showing who did what.
- **Items**: add, rename, set quantity and notes, move to another bin, or remove.
- **Find tab**: search for "extension cord" and see which bin it's in and where (e.g. *Garage › Shelf 2*).
- **Areas tab**: areas of the home → spots within them → bins at each spot.
- **Categories tab**: household-wide categories (e.g. *Holiday*, *Camping*). A bin can be in several.
  Pick them in the bin editor (or create a new one there), tick bins from a category's screen,
  and filter the Bins tab by category with the filter button. Find also matches category names.
- **Pick lists tab**: make a named list of bins to fetch (search, or add a whole category at once). For any bin you
  can tick just the items to pull instead of the whole bin. Then check bins off as you grab them and items as you
  pull them. Lists are grouped by area, so they read in the order you'd walk the house. Checking something off
  counts as opening that bin. Add a bin or item to a list from its screen too (the checklist button, or press and
  hold an item). Several people can check off the same list at once.
- **Easy Add (voice)**: tap the microphone button on the Bins tab (or "Easy Add by voice" on a bin) and say
  what's going in, e.g. "Bin 12: three extension cords, a hammer and two boxes of screws". Bins splits it into
  separate items with quantities, picks the bin from the ID you said (or creates it if it's new), and shows the
  list to fix before you tap Add. Items already in the bin get their count raised instead of a duplicate row.
  Speech is recognized on the iPhone. On iOS 26 devices with Apple Intelligence, Apple's on-device model sorts out
  the items; otherwise a built-in rule-based reader does. No account or API key needed, and you can type instead.
- **Apple Watch app**: shows your pick lists to check off, recent bins, and a bin search with quick add
  (dictate an item into a bin). See *Apple Watch* below.

## Apple Watch

The watch app is installed from the iPhone: once the TestFlight build is on the phone, open the **Watch** app on
the iPhone, scroll to *Available Apps*, and tap **Install** next to Bins.

The watch keeps its own copy of your bins and pick lists, sent from the iPhone whenever something changes, so it
works upstairs even when the phone stays downstairs or is switched off. Check-offs and quick adds made on the
watch show straight away on the watch and wait in a queue until the watch and phone can talk again (Bluetooth
range, or both on the same Wi-Fi); then the phone saves them and they reach everyone else. The bottom of the
watch's home screen shows when it last updated and how many changes are still waiting.

Firebase doesn't support Apple Watch apps, so the watch never talks to Firebase itself; everything goes
through the iPhone app.

## Bin IDs

Short and meant to be hand-written. New bins get the next free `B1`, `B2`, `B3`…; any ID up to
8 characters works (e.g. `G4`). IDs are unique within the household, and lookups ignore case, spaces and dashes.

## How access is counted

An access is logged when someone opens a bin's screen, taps "I just opened this box", or changes its contents.
Repeat views within 10 minutes aren't counted again. The app shows the last 90 days of history; the all-time
count is kept on the bin.

## One-time Firebase setup (about 10 minutes, free)

1. Go to [console.firebase.google.com](https://console.firebase.google.com), sign in with a Google account,
   and click **Create a project** (any name, e.g. "Bins"). Google Analytics can be turned off.
2. **Build › Authentication › Get started**, then enable **Email/Password**.
3. **Build › Firestore Database › Create database**. Pick a location near you and start in **production mode**.
4. In Firestore, open the **Rules** tab, replace everything with the contents of [`firestore.rules`](firestore.rules), and click **Publish**.
5. **Project settings (gear) › Your apps › Add app › iOS**. Bundle ID: `com.saclark3.bintracker`.
   Download **GoogleService-Info.plist** and put it in the `BinTracker/` folder of this repo
   (it identifies the app to Firebase; it isn't a password, and your data is protected by the rules above).

Without that file the app builds but shows a "Firebase isn't set up yet" screen.

The free Firebase "Spark" plan allows 50,000 reads and 20,000 writes a day, far more than a household needs.

## Building

Builds run on GitHub (see `.github/workflows/build.yml`). To build on a Mac with Xcode 27.1 or later (needed for iPhone Duo; older SDKs run in a small compatibility window there):
```
brew install xcodegen
xcodegen generate
open BinTracker.xcodeproj
```

## Guesses in this version (marked `GUESS:` in code)

- ID format `B` + number.
- 10-minute window for de-duplicating repeat views.
- Starter areas offered on first launch: Garage, Basement, Attic, Hall closet, Bedroom closet.
- Email and password sign-in (Sign in with Apple could be added later).
- Any width: narrow screens (iPhone, iPhone Duo closed, Split View) push list → detail; wide screens (iPhone Duo unfolded, iPad) always keep the list on the left and the open bin on the right (the list never slides away), switching live as you fold or unfold. iPhone portrait or landscape; iPad any orientation.

## TestFlight (installing on phones and iPads)

Every push to `main` builds the app on GitHub and uploads it to TestFlight
(`.github/workflows/testflight.yml`). You can also run it by hand from the Actions tab.

One-time setup:
1. **Register the bundle ID**: [developer.apple.com/account](https://developer.apple.com/account) ›
   Certificates, Identifiers & Profiles › Identifiers › **+** › App IDs › App.
   Description `Bins`, Explicit Bundle ID `com.saclark3.bintracker`.
2. **Create the app record**: [appstoreconnect.apple.com](https://appstoreconnect.apple.com) › Apps › **+** › New App.
   Platform iOS, any unique name (e.g. "Bins Home Storage"), the bundle ID above, SKU `bins`.
3. **Create an API key**: App Store Connect › Users and Access › Integrations › App Store Connect API ›
   Team Keys › **+**. Name `GitHub`, access **Admin**. Download the `.p8` file (only possible once) and note the
   **Key ID** and the **Issuer ID** shown above the list.
4. **Add three repository secrets** on GitHub: repo › Settings › Secrets and variables › Actions › New repository secret.
   - `ASC_KEY_ID`: the Key ID
   - `ASC_ISSUER_ID`: the Issuer ID
   - `ASC_KEY_P8`: the full text of the `.p8` file, including the BEGIN and END lines

The Apple Team ID (`SLTV9MC3Y7`) is set in `project.yml`; it isn't secret.

The watch app has its own bundle ID, `com.saclark3.bintracker.watchkitapp`. Xcode registers it automatically
during the TestFlight build (the API key has Admin access). If a build fails with a signing or profile error for
that ID, register it by hand the same way as step 1 (description `Bins Watch`).

If a build fails with "Your account has reached the maximum number of certificates": each build's fresh Mac
makes a development certificate, and the workflow revokes the one it made at the end. To clear leftovers from
older builds, open Actions › TestFlight › **Run workflow** and tick "revoke old dev certs". That only revokes
Apple Development certificates, which nothing else uses here (no Mac); TestFlight builds aren't affected.

Adding testers: in App Store Connect › TestFlight, create an internal group and add yourself.
To add someone else (they install with their own Apple ID), invite them first under Users and Access,
then add them to the group. They'll get an email to install TestFlight and the app.
