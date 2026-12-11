# Seller App Playbook — ko_seller

**Author: Claude Ai** · Last updated: 2026-12-10

The Kariakoo Sellers Flutter app: phone-OTP sign-in, listings, orders,
fulfilment, stock, payouts, buyer chat and notifications. It shares one
Firestore database with the buyer app (`ko`) and the backend
(`kariakoonline_firebase`).

The cross-repo contract lives at
`kariakoonline_firebase/docs/marketplace_contract.md`. Read it before changing
any collection name, field name or status string. A local summary is in
[`docs/contract.md`](docs/contract.md).

---

## 1. Two rules that are not obvious

**This app never writes to `order`.** Firestore rules deny it outright.
Fulfilment goes through the `updateSellerFulfillment` and `sellerReviewReturn`
callables, which enforce the escrow state machine — most importantly that
nothing ships before escrow is funded.

**Queries must match what the rules key off.** Firestore evaluates security
rules *against the query*, not against the documents it would return. A rule
keyed on a field the query does not constrain is rejected before it runs:

| Collection | Query by | Not by |
| --- | --- | --- |
| `seller_orders/*/orders` (collection group) | `sellerOwnerUid` | `sellerId` |
| `seller_payment_method` | `ownerUid` | `sellerid` |
| `payouts` | `sellerOwnerUid` | `sellerId` |

Filtering by the seller id looks more natural and fails with a bare
`permission-denied`. This has now caused two separate outages.

---

## 2. How an order reaches this app

The seller app never reads `order`. A Cloud Function
(`syncSellerOrderProjection`) fans each order out to
`seller_orders/{sellerId}/orders/{projectionId}`, one document per line item,
each carrying `sellerOwnerUid` plus a `rawOrder` / `rawItem` snapshot.
`MarketplaceOrderService` reads those through a collection-group query.

```
order (backend-owned)
  └─ syncSellerOrderProjection
       └─ seller_orders/{sellerId}/orders/*     ← this app reads here
            └─ updateSellerFulfillment (callable) → writes back to order
```

`SellerOrder.id` is `"{orderDocumentId}:{productId}"`, because one order can
appear as several rows. **Every callable needs `orderDocumentId`, not that
composite id** — `OrderProvider._runOrderAction` resolves it. Do not pass
`order.id` to a service method directly.

---

## 3. Listing lifecycle

A seller writes `draft`, `submitted` or `archived` — never `approved`. Only the
`reviewProductSubmission` admin callable publishes, from the ops console at
`/admin.html`.

- **Content edits** (name, description, price, images) send an approved listing
  back to `submitted`. This is deliberate: otherwise an approved listing could
  be swapped for anything after review.
- **Stock and availability** change in place, so managing inventory does not
  cost a seller their slot in the catalogue. The rules pin this to a fixed set
  of keys — `stock`, `color`, `availability`, `allowNegotiation`, `min_order`,
  `wholesaleMinQty`, `updatedAt`. Adding a field to `updateStock` without
  adding it to the rule silently breaks stock updates on live listings.

A listing is visible to buyers only when
`approved == true && availability == true && isDemo != true`.

---

## 4. Store identity

`seller.ownerUid` is **immutable from the client**. A seller signing in on a
new device with the same phone number is linked by the `claimSellerProfile`
callable, which verifies `auth.token.phone_number` against the store's `phone`
server-side and then rewrites that store's products and order projections to
the new uid.

`SellerProfileService.syncSellerByPhone` calls it automatically and surfaces
`SellerProfileException` when the phone does not match. Writing `ownerUid`
directly from the app is denied.

---

## 5. Running it

```bash
flutter pub get
flutter run                 # needs a device with Google Play services for FCM
flutter analyze             # expect 0 errors; the info-level lints are pre-existing
```

Phone OTP will not deliver to an emulator without a Firebase test number
(Authentication → Sign-in method → Phone → test numbers).

---

## 6. What changed on 2026-09-21

### `lib/services/seller_payment_method_service.dart`

`fetchPaymentChannels` queried `where('sellerid', ...)` while the Firestore
rule keys on `ownerUid`, so the query was rejected before it ran and **payout
accounts never loaded**. Now queries by `ownerUid` and filters to the current
store client-side (one account can own more than one store).

This also fixed `setPrimaryChannel`, which reads through the same method.

### `lib/services/seller_profile_service.dart`

`_refreshSellerOwnership` used to write `ownerUid` straight to the seller
document. With the old rules that meant **any signed-in user could take over
any store** found by phone number. It now calls the `claimSellerProfile`
callable and throws `SellerProfileException` with a readable message when the
store belongs to a different phone number.

### `lib/screen/home.dart`

- **"Make Primary" was a no-op** — `onPressed: () {}`. Wired to
  `AuthProvider.setPrimaryChannel`, disabled on the channel that is already
  primary, with success and failure feedback.
- The Payments sheet was a static explainer. It now opens a draggable sheet
  with a **live settlements list** above the flow steps, showing what the
  marketplace owes for each released order, the commission taken, the payout
  destination, and the transfer reference once settled.

### New files

| File | Purpose |
| --- | --- |
| `lib/model/seller_payout.dart` | `payouts` ledger row: gross, commission, net, status, destination |
| `lib/services/seller_payout_service.dart` | streams the seller's own payouts, filtered by `sellerOwnerUid` |
| `docs/contract.md` | pointer to the cross-repo contract and the two query rules above |

### Unblocked by backend changes in the same batch

These needed no code change here, but the app was broken until the backend
shipped:

- **Sellers could not see a single order.** `seller_orders/*/orders` had no
  Firestore rule, so every collection-group read fell through to an admin-only
  catch-all. The rule now grants read on `sellerOwnerUid`.
- **Creating a listing was denied.** The product rule compared
  `reviewedBy`/`reviewedAt`/`rejectionReason` against `null`, but this app
  never writes those keys, and reading a missing key errors in rules.
- **Stock could not be changed on any approved listing.**
- **Push notifications never arrived** — the backend called
  `sendEachForMulticast`, which does not exist in the firebase-admin version
  that was deployed.

---

## 7. Shipping to the App Store and Play Store

### Before the first upload

1. **Generate the upload keystore once, and back it up.** Losing it means you
   can never update the app under the same listing (Play App Signing lets you
   reset an upload key, Apple does not forgive a lost distribution identity).

   ```bash
   keytool -genkey -v -keystore ~/kariakoonline-seller-upload.jks \
     -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   cp android/key.properties.example android/key.properties   # then fill it in
   ```

   `android/key.properties` and `*.jks` are gitignored. Without that file the
   release build silently falls back to the debug key, which Play rejects.

2. **Register the release SHA-1 and SHA-256 in Firebase** for
   `tz.co.oletech.kariakoonlineseller` — both the upload key and the Play App
   Signing key that Google generates after the first upload. Phone auth breaks
   without them; see §8.

3. **Add `ios/Runner/PrivacyInfo.xcprivacy` to the Runner target in Xcode**
   (drag it into the project navigator, tick Runner under Target Membership).
   The file exists but a privacy manifest that is not bundled does not count.

4. Fill in the App Store Connect privacy questionnaire to match that manifest:
   phone number, email, name, photos, payment info and device ID, all linked to
   the user, none used for tracking.

### Version numbers

`pubspec.yaml` is the only place to change them:

```yaml
version: 1.0.0+2      # versionName 1.0.0, versionCode 2
```

`android/local.properties` also holds `flutter.versionCode`, which makes it
look like a second source of truth. It is not — the Flutter tool rewrites it
from pubspec on every build, and it is gitignored. Do not edit it.

Google Play retires a version code the moment an artifact using it is
uploaded, even if that upload was rejected and never released. A rejected
build still burns its number, so bump the `+N` before every re-upload.

### Building

```bash
flutter build appbundle --release    # Play
flutter build ipa --release          # App Store
```

### Always install and launch a release build before uploading

```bash
flutter build apk --release
adb install -r build/app/outputs/flutter-apk/app-release.apk
adb shell am start -n tz.co.oletech.kariakoonlineseller/.MainActivity
adb logcat -d --pid=$(adb shell pidof tz.co.oletech.kariakoonlineseller) | grep "E flutter"
```

A successful `flutter build` says nothing about whether the app starts. Two
separate startup failures shipped to Play because the build was green:

- `namespace` was changed without moving `MainActivity.kt`, so the manifest's
  `.MainActivity` resolved to a class that did not exist and Android could not
  launch the activity at all.
- `firebase_core_platform_interface` was pinned in `dev_dependencies` to an
  old version, so the Dart pigeon client used
  `dev.flutter.pigeon.FirebaseCoreHostApi.initializeCore` while the native
  plugin listened on
  `dev.flutter.pigeon.firebase_core_platform_interface.FirebaseCoreHostApi.initializeCore`.
  `Firebase.initializeApp` threw and `main()` never reached `runApp`.

Neither shows up in a build log, in `flutter analyze`, or in a debug run on a
machine with a warm cache. Launch the release artifact.

### Verify the bundle before uploading

```bash
./tool/check_16kb.sh
```

Google Play requires every app targeting Android 15+ to support 16 KB memory
page sizes, and refuses updates that do not from 1 February 2027. The check
confirms that every 64-bit native library is aligned to at least 16 KB and
that `extractNativeLibs` is false. It passes because `ndkVersion` is r28;
dropping back to an NDK older than r27 would silently produce 4 KB-aligned
libraries that Play rejects.

Also worth eyeballing each time:

```bash
keytool -printcert -jarfile build/app/outputs/bundle/release/app-release.aab \
  | grep -E 'Owner|SHA1'        # must not say CN=Android Debug
```

### iOS push notifications need the capability, not just the background mode

FCM on iOS needs **both**:

1. **Push Notifications** capability — this is what writes `aps-environment`
   into `Runner.entitlements` and enables the capability on the App ID. Without
   it iOS never issues an APNs token, `getToken()` comes back empty, and
   sellers silently receive no order alerts. Add it in Xcode under
   Signing & Capabilities -> + Capability -> Push Notifications.
2. **Background Modes -> Remote notifications** — already set. This only lets
   the app process a push in the background; on its own it grants nothing.

Check it is really there:

```bash
grep -r "aps-environment" ios/Runner/*.entitlements
grep "CODE_SIGN_ENTITLEMENTS" ios/Runner.xcodeproj/project.pbxproj
```

Both must return something. An empty result means push is dead on iOS no
matter what the Dart code does.

Separately, Firebase needs an **APNs authentication key** (.p8) uploaded under
Project settings -> Cloud Messaging -> Apple app configuration. Without it FCM
has no way to reach APNs even once the entitlement is right.

### The two privacy declarations must agree

Apple's `ios/Runner/PrivacyInfo.xcprivacy`, the App Store Connect privacy
questionnaire, and Google Play's Data safety form all describe the same app.
Reviewers compare them, and a mismatch is a known rejection trigger. Declare
these eleven, all linked to the user, none used for tracking, all for app
functionality:

| Apple manifest key | Play Data safety | What it is |
| --- | --- | --- |
| `PhoneNumber` | Phone number | sign-in identity |
| `EmailAddress` | Email address | optional store contact |
| `Name` | Name | store / owner name |
| `PhysicalAddress` | Address | shop address, areas served |
| `UserID` | User IDs | Firebase uid, seller id |
| `PaymentInfo` | User payment info | payout account number |
| `OtherFinancialInfo` | Other financial info | settlement and payout records |
| `PhotosorVideos` | Photos | product images, shop logo |
| `EmailsOrTextMessages` | Other in-app messages | order chat |
| `OtherUserContent` | Other user-generated content | listings |
| `DeviceID` | Device or other IDs | FCM token |

Nothing is shared with third parties: Firebase is a processor acting on our
behalf, which both stores exclude from "sharing". There is no advertising or
analytics SDK in this app, so no Advertising, Analytics or Personalization
purpose applies anywhere.

Adding a package that collects something new means updating all three.

### iPhone only

`TARGETED_DEVICE_FAMILY` is `"1"` in all three build configurations, and
`Info.plist` declares portrait only with no `~ipad` orientations. The App
Store then treats this as an iPhone app: reviewers do not run it on an iPad,
and no iPad screenshots are required. Verify on the built app rather than the
project file, since a stale `DerivedData` can hide a change:

```bash
/usr/libexec/PlistBuddy -c "Print :UIDeviceFamily" \
  build/ios/iphoneos/Runner.app/Info.plist    # must print only 1
```

### iOS deployment target

The app targets **iOS 15.0**, set in three places that must agree:
`ios/Podfile`, the three `IPHONEOS_DEPLOYMENT_TARGET` entries in
`ios/Runner.xcodeproj/project.pbxproj`, and `MinimumOSVersion` in
`ios/Flutter/AppFrameworkInfo.plist`. Firebase 4.x and cloud_functions 6.x all
declare `deployment_target = '15.0'`; anything lower fails `pod install` with
"requires a higher minimum iOS deployment version".

After changing Firebase versions, regenerate the lock rather than reusing it:

```bash
cd ios && rm -rf Podfile.lock Pods && pod install
```

`Podfile.lock` pins the native Firebase SDK (currently 12.19.0). Leaving a
stale lock produces "CocoaPods could not find compatible versions for pod
Firebase/CoreOnly" even after the deployment target is correct.

### Store requirements this app satisfies, and where

| Requirement | Where it lives |
| --- | --- |
| In-app account deletion (Apple 5.1.1(v), Play) | Settings → Delete Account, backed by `deleteSellerAccount` |
| Privacy policy reachable in-app | Settings → Privacy Policy, `kPrivacyPolicyUrl` in `utils/style.dart` |
| Play target API level | `targetSdkVersion 36` |
| 16 KB memory page sizes | NDK r28 + `extractNativeLibs=false`; verify with `tool/check_16kb.sh` |
| Edge-to-edge (enforced, no opt-out at 36) | bottom bar pads by `viewPaddingOf().bottom`, all 14 modal sheets use `useSafeArea`, dark system bar icons set in `main.dart` |
| iOS camera and photo permission strings | `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription` in `Info.plist` |
| Apple privacy manifest | `ios/Runner/PrivacyInfo.xcprivacy`, added to the Runner target's Resources phase |
| iPhone only | `TARGETED_DEVICE_FAMILY = "1"`, portrait only, no `~ipad` orientation key |
| Export compliance | `ITSAppUsesNonExemptEncryption = false` |

Account deletion is deliberately refusable: `checkSellerAccountDeletion`
returns blockers while buyer money is still in escrow or a payout is owed, and
the app shows them. Reviewers accept a documented hold like this; what they
reject is having no deletion path at all.

## 8. When something breaks

| Symptom | Cause to check first |
| --- | --- |
| Order list empty, no error | the `orders` collection-group index is still building, or the seller doc has no `ownerUid` — sign out and in to re-run the claim |
| `permission-denied` on a list screen | a query filtering on a field the rule does not key off (§1) |
| Saving a product fails | the moderation fields are not one of draft / submitted / archived, or `seller.ownerUid` does not match |
| Stock update fails on a live listing | a key outside the allowed inventory set was included in the write |
| Fulfilment button errors "Wait for escrow funding" | correct — the order is not `escrow_held` yet. Never ship before it is. |
| Sign-in: "Hatukuweza kutuma msimbo" with a code in brackets | read the code. `app-not-authorized`, `invalid-app-credential`, `captcha-check-failed` or `missing-recaptcha-token` point at the reCAPTCHA keys (§9); `too-many-requests` and `quota-exceeded` are Firebase limits; `operation-not-allowed` means the number's country is not on the SMS allowlist |
| Order shows "Inasubiri ukubali" but the seller cannot accept | the wallet is short (`insufficient_credit`); the sheet offers "Ongeza salio" |
| Account tab has no "Salio" button, dashboard shows escrow wording, although the marketplace is in direct mode | `CreditProvider.enabled` is false: `openSellerCredit` has not answered yet on this phone. The app now shows the mode it remembered from the last answer, retries (3 s, 6 s, 12 s, 24 s, then every minute) and asks again whenever the app returns to the front. Before 2026-12-11 it asked once at start-up, so one lost request hid direct mode until the app was restarted. Check the function's log for a call at the time the app was opened. |
| Seller cannot accept and the sheet says "Unadaiwa … kikomo ni …" | the store owes the limit (`owe_limit_reached`); "Jinsi ya kulipa" opens the fee screen. Staff record the payment in the console and the order can be accepted |
| Screen still says "Salio la duka" with a top-up section | the backend answered `oweLimit: 0` (prepaid). The owed model is on only when `SELLER_OWE_LIMIT` is above 0 in the backend (§12) |
| A listing shows the same number for "your price" and "buyers see" for more than a few seconds | the backend trigger `syncProductMarketPrice` has not priced it: not deployed, or the fee percent is 0 |
| Credit screen says buying is unavailable | not Android, Play billing unreachable, or the `credit_*` products are not active in Play Console |
| Paid on Play but no credit | `verifyCreditPurchase` could not verify the token (API not enabled, service account not invited, or the token was already used); the purchase stays unconsumed and is retried on the next app start |
| No notifications | the token is registered on `seller.fcmTokens`; confirm the doc id is right and notifications are permitted on the device |

Order actions surface their reason through `OrderProvider.lastError`; show it
rather than a generic failure, since the callables return messages written for
sellers.

---

## 9. Direct orders, prepaid credit and simple sign-in (2026-12-10)

The backend can run checkout in two modes (`CHECKOUT_MODE`, see the contract).
In **direct** mode the buyer pays the seller in person and Kariakoonline earns
a commission taken from credit the seller bought in advance. Both kinds of
order can exist at once, so the app decides **per order** (`SellerOrder.isDirect`)
and only uses the server setting (`CreditProvider.enabled`, from the
`openSellerCredit` callable) to choose what the dashboard shows. When that
callable is missing or says `escrow`, the app looks exactly as it did before.

```
new order        "Inasubiri ukubali"   buyer name, phone and address hidden
  ├─ Kubali oda  acceptSellerOrder     fee leaves the wallet, contact appears
  │                └─ not enough credit → "Ongeza salio" (CreditScreen)
  ├─ Kataa oda   declineSellerOrder    free before acceptance
  └─ no answer in 48 h                 the backend cancels it
accepted         Piga simu / WhatsApp, then
                 Nimefunga mzigo → Mzigo uko njiani → Mzigo umefika, nimelipwa
cancelled after acceptance             the fee stays; "Omba ada irudishwe"
                                       sends requestCommissionReversal to staff
```

| File | What it does |
| --- | --- |
| `lib/services/seller_credit_service.dart` | `openSellerCredit`, the wallet and ledger streams (`seller_credit/{sellerId}` and `/entries`, queried by `sellerOwnerUid`), `verifyCreditPurchase` |
| `lib/provider/credit_provider.dart` | balance, history, Play Billing purchase flow |
| `lib/screen/credit.dart` | "Salio la duka": balance, top-up packs, how it works, history |
| `lib/screen/direct_order_sheet.dart` | the order sheet for direct orders, and the status label and colour used on order cards |
| `lib/screen/direct_dashboard_card.dart` | balance and "orders waiting" banner on the dashboard |
| `lib/model/order_item.dart`, `lib/services/marketplace_order_service.dart`, `lib/provider/order_provider.dart` | the direct fields and the accept / decline / reversal actions |

**The wallet is read-only here.** Rules deny every client write to
`seller_credit` and `credit_purchases`; all changes go through callables.

**Buying credit (Android only).** The packs are Google Play consumable
products whose ids and values come from the server (`CREDIT_PACKS`, default
`credit_5000`, `credit_10000`, `credit_30000`). The app buys with
`autoConsume: false`, sends the purchase token to `verifyCreditPurchase`, and
consumes the purchase only after the server has added the credit, so an
interrupted purchase is picked up again on the next start. iOS has no in-app
top-up: staff add credit from the KO Console. Before this works live:

1. Create the three in-app products in Play Console with those exact ids.
2. Enable the Google Play Android Developer API in the Firebase project and
   invite the Cloud Functions service account in Play Console (Users and
   permissions) with access to financial data and orders.
3. Ship a build that contains `in_app_purchase` (version code above the one
   on Play).

**Sign-in.** `login.dart` is one field with a fixed +255 prefix and one
button; `verification.dart` is six boxes over a single hidden field that
submits itself. `OtpService` turns Firebase error codes into plain Swahili and
keeps the raw code in brackets so a screenshot from a seller is enough to
diagnose.

**Sign-in codes: what was found and changed on 2026-12-10.** The Firebase
project enforces reCAPTCHA SMS defence. Two things were wrong, and the record
of which one mattered is incomplete, so read this carefully:

1. The reCAPTCHA keys selected for Android and iOS ("Android Seller", "iOS
   Seller") only allowed the *buyer* app id. The seller package and bundle id
   were added to both that day (Google Cloud Console → Security → reCAPTCHA).
2. The app never prepared reCAPTCHA before asking for a code. `OtpService.warmUp()`
   now calls `initializeRecaptchaConfig()` when the login screen opens.

A code arrived on a real phone with the new build *before* change 1 was made,
so change 2 (or simply the fresh install) was enough on that device. Change 1
was made anyway because a key that does not list the app is a refusal waiting
to happen. If codes fail again for real Tanzanian numbers, look at the
toll-fraud rule (block at score 0.5) in Authentication → Settings → SMS before
anything in the app. If codes still fail for real Tanzanian numbers after
that, look at the toll-fraud rule (block at score 0.5) in Authentication →
Settings → SMS before anything in the app.

---

## 10. Listings (2026-12-10)

`lib/screen/listings.dart` holds the listing grid on the account tab
(`ListingManager`) and the sheet that opens from a listing
(`ProductPreviewSheet`). What changed and why:

- **No invented numbers.** The app used to fill new listings with made-up
  views, likes and reviews. Every number shown now comes from the product
  document: `viewer` (views), `num_order` (units ordered) and
  `aggregateRating` (reviews and rating). Likes are not recorded anywhere, so
  they are not shown. The store rating on the account header is the average of
  real reviews, or "–" when there are none.
- **Status is live.** `ProductProvider` listens to the seller's products
  (`MarketplaceProductService.watchSellerProducts`), so an approval or a
  rejection appears within seconds. Before, the list was read once at start-up
  and "Under review" stayed until the app was restarted.
- **Rejections say why.** A listing the marketplace sent back shows the
  reviewer's note (`rejectionReason`).
- **All photos.** The sheet pages through every photo in `gallery`; the grid
  card shows how many there are. In the form, the photo marked as cover is
  saved first (it used to be ignored), and photos can be removed.
- **Editing.** `NewProductScreen(product: ...)` edits a listing. The Firestore
  rules decide what happens next, and the form follows them: on a live listing
  a change to stock or negotiation only is saved in place
  (`updateInventory`) and the listing stays live; any change to photos, name,
  category, price or description sends it back for review after the seller
  confirms, because the rules only accept such an edit in a non-live state.
- **Filter that filters.** The old Filter button opened a sheet whose options
  did nothing. It is replaced by status chips with counts, shown only when
  the listings are not all in the same status.

## 11. Account tab (2026-12-10)

The account tab is laid out like an Instagram profile, because that is a
screen most sellers already know how to read. Top to bottom
(`AccountSection` in `lib/screen/home.dart`):

- **Name bar** (`_ProfileTopBar`): the store name, which opens the
  switch-account / log-out sheet; a plus that opens the new-product form; and
  the menu, which opens Settings. Settings is no longer a button in the row
  below.
- **Photo and numbers** (`_AccountHeader`): the store photo (tap to change
  it) beside Listings, Followers and Rating. All three are real: the count of
  the seller's listings, `followerCount` on the seller document, and the
  average of real reviews ("–" when there are none).
- **Bio lines**: store name, business type, the bio if the seller wrote one
  (the placeholder a new account starts with is not shown), whether the store
  is active, then phone and email.
- **Buttons** (`_AccountActions`): Edit profile, Contact, and, when the
  marketplace is in direct mode, Salio (store credit).
- **Payment methods** (`_PaymentMethods`): circles in a row, like story
  highlights. The green ring marks the primary one.
- **Listings** (`ListingManager` in `lib/screen/listings.dart`): two tabs.
  The first is a three-across photo grid; each square shows the price (or
  "Out of stock"), a stack icon when there are several photos, and the status
  when the listing is not live. The second is the earlier card view with
  name, price and stock spelled out. Tapping either opens the same listing
  sheet (§10).

Text that sits in a fixed space (the three numbers, the buttons, the labels
on a photo square) is allowed to grow only a little with the phone's font
size and then scales to fit, so nothing is cut off on a small phone with a
large font. Everything else follows the phone's setting in full.

---

## 12. Fee on top of the seller's price, and what the store owes (2026-12-11)

What a seller needs to understand, and what the app now says in those words:

1. They type the price **they want to be paid** (20,000).
2. Kariakoonline adds its fee on top (10%), so **buyers see 22,000**.
3. The buyer pays the seller 22,000 on delivery. 20,000 is theirs; 2,000 is
   the fee they **owe** Kariakoonline.
4. The fee is added to what they owe when they accept the order. When they
   owe the limit (50,000), they get no new orders until they pay.

Where this shows:

- **Product form** (`lib/screen/new_product.dart`): the fields are "Your
  retail price" / "Your wholesale price per unit", and `BuyerPriceNote` under
  each says "Buyers will see TZS 22,000" with the split, updating as they
  type.
- **Listings** (`lib/screen/listings.dart`): the headline price everywhere is
  the seller's own; the preview sheet adds "Buyers see TZS …"
  (`listingBuyerPriceLabel`).
- **Fee screen** (`lib/screen/credit.dart`, opened from the dashboard card,
  the account tab button "Ada", and Shortcuts): `OwedCard` (amount owed, bar
  towards the limit, red at the limit), `FeeExample` (the four steps above
  with real numbers from the backend's percent and limit), "Jinsi ya kulipa"
  (the backend's `paymentInstructions`), and the history, where a recorded
  payment reads "Umelipa Kariakoonline".
- **Order sheet** (`lib/screen/direct_order_sheet.dart`): before accepting it
  lists "Mnunuzi atakulipa", "Ada ya Kariakoonline" and "Unabaki na".

Rules for whoever changes this:

- `ProductItem.retailPrice`, `wholesalePrice`, `price` and `unitPrice` are the
  **seller's** prices. What buyers pay is `marketRetailPrice` /
  `marketWholesalePrice`, read from the document once the backend has priced
  it. Do not show a market price as the seller's, or the fee gets added to it
  again on the next save.
- The app writes `sellerRetailPrice` / `sellerWholesalePrice`. It also writes
  its own guess of the buyer price (`lib/utils/pricing.dart`,
  `marketPriceFor`: plus the percent, rounded up to a whole TZS 100), but the
  backend replaces it; the two are tested against the same cases
  (`test/pricing_test.dart`).
- Stock-only edits (`updateStock`, `updateInventory`) must keep writing no
  price field, or the rules stop treating them as inventory edits.
- The model comes from the backend (`CreditProvider.usesOweLimit`,
  `oweLimit`, `owed`, `blocked`). With `oweLimit` 0 every screen falls back to
  the prepaid wording ("Salio la duka", "Ongeza salio").

Checked on 2026-12-11: `flutter analyze` (no errors or warnings), `flutter
test` 35/35, and rendered at 360 dp and at 320 dp with 1.3× text.

## 13. The buyer pays the seller, and sends proof (2026-12-12)

In direct mode the buyer now pays the store **after it accepts**, by mobile
money or bank, to a payment method the store added, and then sends proof
(the SMS pasted, a photo of the receipt, or both). The backend reads the
amount and the transaction code out of the SMS as hints. The seller checks
their **own** M-Pesa or bank statement and answers. Contract: "Paying the
seller and proof of payment" and "Reviews" in
`kariakoonline_firebase/docs/marketplace_contract.md`.

```
accepted        paymentStatus pay_on_delivery      "Mnunuzi bado hajatuma uthibitisho…"
buyer sends     paymentStatus payment_submitted    badge "Amelipa – thibitisha", push payment_submitted
  ├─ Nimepokea malipo  confirmOrderPayment {orderId, received: true}
  │                    → proof confirmed, paid_to_seller   "Malipo yamethibitishwa."
  └─ Sijapokea         confirmOrderPayment {orderId, received: false, note}
                       → proof rejected, payment_rejected  "Tunasubiri mnunuzi atume tena."
                         (the buyer can send again)
```

| Where | What |
| --- | --- |
| `lib/model/order_item.dart` | `OrderProof` gained `smsText`, `amountClaimed`, `amountDue`, `amountMatches`, `duplicateOrderNumber`, `method`, `sellerNote`, `submissionCount`. `SellerOrder.paymentStatus`, `awaitsPaymentConfirmation`. |
| `lib/services/marketplace_order_service.dart` | On a direct order `paymentProof.status` maps `submitted` → `submitted`, `confirmed` → `verified`, `rejected` → `rejected`; no proof is `missing` (or `verified` once the seller marked it delivered and paid). Escrow orders are parsed as before. `confirmPayment` calls `confirmOrderPayment` with the order **document** id (the same id `acceptSellerOrder` gets). `marketplaceOrderError` turns refusals into Swahili: `no_proof_waiting`, `owe_limit_reached`, `permission-denied`, `unauthenticated`, no network. `orderFromProjection` maps one `seller_orders` document (used by the stream, and by the tests). |
| `lib/screen/direct_order_sheet.dart` | `BuyerPaymentSection` ("Malipo ya mnunuzi"): bei ya oda, kiasi kwenye SMS (red warning when `amountMatches == false`), namba ya muamala, the full SMS (selectable), receipt thumbnail → `ReceiptPhotoScreen` (pinch to zoom), red warning when the code was already used on another order, the "check your own statement, SMS can be faked" note, then the two buttons. "Nimepokea malipo" asks once more ("Umeona TZS … kwenye M-Pesa au taarifa ya benki yako?"); "Sijapokea" asks for a reason (at least 3 characters, the backend requires it). The section sits at the top of an accepted order while a proof waits, below the buyer otherwise. |
| `lib/screen/home.dart` | Order cards show the red badge "Amelipa – thibitisha"; those orders count in the Orders tab badge. |
| `lib/screen/direct_dashboard_card.dart` | Banner "Mnunuzi amelipa oda #…" (opens the order) and, when the store has no payment method, "Ongeza njia ya malipo" (opens the add sheet). |
| `lib/services/push_notification_service.dart` | `resolveNotificationTargetTab`: `payment_submitted` → Orders tab and the order sheet opens; `order_reviewed` → Account tab (where reviews are), no order sheet. |

**Payment methods.** Buyers now see them at checkout and on every order
(`sellerPaymentMethods` is copied onto the order), so the add sheet asks for
each kind in its own words (`paymentChannelFormSpec` in
`lib/model/payment_channel.dart`) and checks the number
(`validatePaymentAccountNumber`): M-Pesa, Mixx by Yas (Tigo Pesa) and Airtel
Money take a Tanzanian mobile number; Lipa Namba 4 to 12 digits; Bank an
account number plus "Benki na tawi" (required, goes in `instructions`);
Cash needs no number. The first method a store adds becomes its primary one.
In direct mode the sheet and the account tab say that buyers see the name,
number and instructions. Labels: "M-Pesa", "Mixx by Yas (Tigo Pesa)"
(`shortLabel` "Mixx by Yas" under the circle). The stored `type` values did
not change, only the text.

**Reviews.** `lib/services/seller_review_service.dart` reads
`order_reviews where sellerId in [store ids]` (sorted here, no index needed)
and `review_stats/seller__{id}` for the count and average;
`lib/screen/store_reviews.dart` shows "Maoni ya wanunuzi" on the account tab
(average, stars, count, latest 5). Read once when the tab is built. The
"Rating" number in the account header still comes from the listings, as
before (§10/§11).

Checked on 2026-12-12: `flutter analyze` (no errors or warnings; only infos
that were there before), `flutter test` 61/61 (`test/buyer_payment_test.dart`
covers parsing, the section's states and buttons, error mapping, payment
number checks, push routing, the dashboard banners and reviews, and renders
the section, the dashboard card and the reviews at 288 dp with 1.3× text).

## 14. No cancelling once money is in play; "Ripoti tatizo" (2026-12-12)

The seller must not be able to take the buyer's money and then say the sale
did not happen. The backend refuses `declineSellerOrder` (and
`requestCommissionReversal`) with `failed-precondition` and `details.reason`
`payment_submitted` (proof waits for the seller's answer), `paid` (paid,
proof confirmed or `paid_to_seller`) or `dispute_open` (a problem report is
open). "Sijapokea" (proof rejected) lifts the lock. Backend:
`directPaymentLock`, `reportOrderProblem`, `resolveOrderProblem` in
`kariakoonline_firebase/functions/index.js`.

- `SellerOrder.cancelLock` (`lib/model/order_item.dart`) mirrors
  `directPaymentLock` in the same order (dispute, then paid, then submitted)
  and returns a `DirectOrderLock` whose `reason` is the backend string.
  `canRequestCommissionBack` is false while locked; `canReportProblem` is an
  accepted direct order that is not cancelled. New fields parsed from
  `rawOrder`: `disputeStatus`, `disputeOpenedBy`, `disputeReason`,
  `problemReports` (`OrderProblemReport {by, reason, at}`, oldest first),
  `disputeResolutionNote`.
- Order sheet (`lib/screen/direct_order_sheet.dart`): "Mauzo hayakufanyika",
  "Kataa oda" and "Omba ada irudishwe" are hidden when locked, with
  `directOrderLockMessage` in their place. `OrderSafetyActions` holds the
  cancel button (or the lock note) and "Ripoti tatizo" ("Ongeza maelezo ya
  tatizo" while one is open), also on finished orders. `ReportProblemSheet`:
  quick choices plus text, `composeProblemReport` (a choice is enough;
  "Nyingine" or no choice needs at least 5 characters, as the backend does).
  `OrderProblemSection`: "Tatizo limeripotiwa – Kariakoonline itawasiliana
  nawe" with each report, or the staff note once resolved. Staff
  cancellation reads "Imefutwa na Kariakoonline." The list chip says
  "Tatizo limeripotiwa" while a report is open.
- `marketplaceOrderError` maps `payment_submitted`, `paid`, `dispute_open`
  and `not_accepted` to Swahili; `declineOrder`, `requestCommissionBack` and
  the new `reportProblem` now go through it.
- Push `problem_reported` (and `problem_resolved`) → Orders tab, and the
  order sheet opens (same path as `payment_submitted`).

Checked on 2026-12-12: `flutter analyze` (no errors or warnings), `flutter
test` 88/88 (`test/order_problem_test.dart`: lock per state, parsing, buttons
per state, report sheet validation, error mapping, push routing, 288 and
320 dp with 1.3× text).
