# Water POS mobile apps (Flutter)

Three Play Store apps, one shared code base:

| Folder | App | For | Status |
|---|---|---|---|
| `apps/my_water` | **My Water** | the shop's customers | ready to run |
| `apps/rider` | **Water POS Rider** | riders | ready to run |
| `apps/staff` | **Water POS** | owner, manager, cashier | ready to run |
| `packages/water_core` | shared code | server connection, sign-in, formats, theme, widgets | |

They talk to the same Water POS server as the website (`/api/v1/...`). Nothing changes on the server.

## Run My Water on your phone, with the server on your laptop

You need: Flutter (3.22 or newer, `flutter doctor` all green for Android), the Water POS server running on the
laptop (http://localhost:8090), and the phone with **USB debugging** on.

1. Open PowerShell in this `mobile` folder and prepare the app (once):
   ```
   .\tool\setup_android.ps1 -App my_water -Label "My Water"
   ```
2. Connect the phone by USB and let the phone reach the laptop's server:
   ```
   adb devices                     # the phone must be listed as "device"
   adb reverse tcp:8090 tcp:8090   # phone's localhost:8090 = laptop's server (repeat after reconnecting)
   ```
   (Server on port 8010 instead? use `adb reverse tcp:8090 tcp:8010`.)
3. Run it:
   ```
   cd apps\my_water
   flutter run
   ```
4. In the app: shop address `localhost:8090`. Then sign in with a customer's mobile number and the PIN from
   Water POS > Customers > (customer) > Customer app > Give app access.

Phone on the same Wi-Fi instead of USB: use the laptop's address, e.g. `192.168.100.36:8090`.
Your cloud server: `13-202-16-230.sslip.io` (https is added by itself).

## Run the Rider app
```
.\tool\setup_android.ps1 -App rider -Label "Water POS Rider"
cd apps\rider
flutter run
```
Shop address `localhost:8090`, then a rider's username and password (demo: rider1 / rider1234).
If both apps run on the same phone, the second `flutter run` installs next to the first (different package IDs).

## Run the staff app (owner, manager, cashier)
```
.\tool\setup_android.ps1 -App staff -Label "Water POS"
cd apps\staff
flutter run
```
Shop address `localhost:8090`, then e.g. owner / owner12345, manager1 / manager123 or cashier1 / cashier123.
Tabs follow each person's permissions: Home (dashboard), Counter, Deliveries, Customers, More
(Khata & bills, today's sales, close the day). Reports, stock, expenses and settings stay on the website.

## Build for one shop (no address question)
```
flutter run --dart-define=SERVER=https://atomswater.waterpos.pk
flutter build appbundle --release --dart-define=SERVER=https://atomswater.waterpos.pk
```

## Before the Play Store
- App icon and name, package ID (`pk.waterpos.mywater`), signing key, version: see the store guide that comes with the next stage.
- Remove `android:usesCleartextTraffic="true"` for the store build (only needed for http testing).

## App icons
Each app has its own icon (My Water: aqua drop with a house; Rider: orange delivery truck; Water POS: dark teal with an aqua drop),
in `apps/<app>/android/app/src/main/res/` (all sizes + the round "adaptive" icon of newer Android phones).
Unzipping this folder over your project replaces Flutter's default icon. Then `flutter run` again (a hot restart does not change the icon).
Play Store icons (512 x 512): `store_icons/`.
