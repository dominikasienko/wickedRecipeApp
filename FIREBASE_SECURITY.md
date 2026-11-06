# Firebase security and operations

## Implemented data layout

- `users/{uid}` stores the private profile. Firestore access is bound to the authenticated UID.
- `recipes/{recipeId}` remains the existing private recipe collection; every document has an immutable `userId` owner. Recipe queries include that UID.
- `users/{uid}/mealPlan/{mealId}`, `waterRecords/{dayId}`, `shoppingLists/current`, and `settings/preferences` hold account-specific data.
- `users/{uid}/auditEvents/{eventId}` stores metadata-only audit events created by trusted Cloud Functions. Client writes are denied.
- Profile and recipe images are private JPEG objects at `users/{uid}/profile.jpg` and `user_recipes/{uid}/{recipeId}.jpg`.

`firestore.rules` and `storage.rules` deny unmatched access. The client verifies UID ownership before reads and writes; the rules independently enforce ownership, field allowlists, data types, and supported value ranges. Meal creation also checks that the referenced recipe document belongs to the same UID. Planned meal documents have their own stable IDs and carry only a recipe reference, date, category, servings, and timestamps.

## Audit and deletion lifecycle

Cloud Functions write audit metadata for profile, recipe, meal plan, hydration, shopping-list, settings, and image changes. Events do not contain profile values, health values, credentials, or full before-and-after documents. The default retention parameter is 180 days and is bounded to 30–730 days; `expiresAt` TTL policies are declared in `firestore.indexes.json`. Confirm the retention period and whether it meets the controller's documented purpose before deployment.

Account deletion is a callable function that requires a recently authenticated Firebase ID token, marks deletion in progress, recursively deletes the UID's Firestore profile tree and owned root recipes, removes UID-scoped Storage objects, then deletes the Authentication user. A failed request changes the marker to `failed` so subsequent user activity can be audited; retries are supported. The marker expires after seven days. Firebase TTL deletion is eventual, so the marker is a temporary processing control, not a promise of immediate TTL cleanup.

## App Check

The iOS app installs App Check before `FirebaseApp.configure()`: simulator builds use the debug provider; physical devices use App Attest with a DeviceCheck fallback. Enforcement has **not** been enabled here. Register a simulator's generated debug token only in the Firebase Console for the intended development app; never put that token in source control. Verify App Attest on signed physical devices and review Firebase App Check metrics before enabling enforcement, service by service. Keep an authorized recovery path for unsupported devices and development environments.

## Region and data-processing review required

The Functions code currently pins `europe-west1`; that is local source configuration and has not been deployed. The repository's Firebase client configuration does not reveal the provisioned Firestore database or Cloud Storage bucket locations. Confirm both in the Firebase/Google Cloud Console before deployment and check that the explicit Functions region is appropriate for the actual trigger resources. Do not recreate or move production resources as part of this change.

Firebase's current privacy documentation states that Firebase Authentication runs in US data centers. Firebase services without a selected data location may process or store data in Google facilities globally. Therefore, this code does **not** establish EU-only processing or by itself establish GDPR compliance. Review the current Firebase Data Processing and Security Terms, subprocessors, transfer basis, privacy notice, consent flows, retention, and controller/processor responsibilities with the project owner and counsel.

Also review Firebase project IAM roles and service-account access, API restrictions, backup/export access, and audit-log access. No service-account key or production credential belongs in this repository.

## Emulator and deployment workflow

Install the test dependencies, then run Firestore and Storage rules tests against the local emulators:

```sh
cd firebase/tests
npm install
npx firebase emulators:exec --project demo-recipeplannerios --only firestore,storage "npm test"
```

Build the Functions TypeScript locally with `npm --prefix functions ci && npm --prefix functions run build`. The emulator tests are configured in `firebase.json`; they use demo project ID `demo-recipeplannerios` and must not connect to production.

After reviewing emulator results and confirming the production project, regions, App Check registrations, IAM, retention, and indexes, the deployment commands are:

```sh
firebase deploy --only firestore:rules,firestore:indexes,storage
firebase deploy --only functions
```

These commands were not run as part of this repository change. Production rules, functions, indexes, App Check enforcement, and TTL policies remain undeployed until the owner performs the console and deployment steps.
