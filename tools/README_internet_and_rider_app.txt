WATER POS - INTERNET ACCESS AND THE RIDER APP
=============================================

Goal: riders use Water POS on their phone anywhere (mobile data, not only the shop Wi-Fi),
as an app with its own icon, over a secure https address.

How it works: the shop computer keeps running Water POS. A small Cloudflare program on it
connects OUT to Cloudflare; phones open https://app.yourshop.pk and Cloudflare passes them
to the shop computer. No router settings, no fixed IP, the data stays on your computer.


A. WHAT YOU NEED (once)
-----------------------
1. A free Cloudflare account:  https://dash.cloudflare.com/sign-up
2. A domain name, e.g. atomswater.pk or atomswater.com (from any seller; about the price
   of a few cans of water a month). In Cloudflare: "Add a site", choose the free plan,
   and change the domain's nameservers at the seller to the two Cloudflare gives you.
   When Cloudflare says the site is "Active", continue.
   (No domain yet? Step C2 gives a temporary address for testing.)


B. THE SERVER MUST RUN FROM THIS COMPUTER
-----------------------------------------
If you only ever used "npm run dev", do these first (double-click in the tools folder):
   2_build_app.bat          builds the screens
   3_install_autostart.bat  server starts with Windows on port 8080
Do NOT run 1_setup_live_database.bat if you already have real data: it makes a new,
empty database. Your current database keeps working.
Check: http://localhost:8080 opens Water POS on this computer.


C. PUT IT ON THE INTERNET
-------------------------
C1. Permanent address (recommended)
    Double-click 6_internet_access.bat
    - Windows asks for administrator permission: Yes.
    - Type the address, e.g.  app.atomswater.pk
    - A browser opens: sign in to Cloudflare and pick your domain.
    - It sets everything up, starts with Windows, and tests the address.
    It also makes the server safe for the internet (new secret sign-in key, developer
    pages off). Everyone signs in once more after that.

C2. Just testing today, no domain:
    6_internet_access.bat -Try
    Shows an address like https://something.trycloudflare.com while the window is open.
    It changes every time, so do not give it to riders for daily use.

To stop internet access:  6_internet_access.bat -Remove


D. INSTALL THE APP ON THE RIDER'S PHONE
---------------------------------------
Android (Chrome):
   1. Open https://app.atomswater.pk and sign in as the rider.
   2. Tap Me > "Install the app on this phone" (or Chrome's ⋮ menu > Install app).
   3. The app appears on the home screen and in the app list, opens full screen,
      and stays signed in.
iPhone (Safari):
   Open the address, tap Share > Add to Home Screen.

Counter staff and the owner can install it the same way on phones and tablets.


E. OPTIONAL: AN APK FILE (Play Store style)
-------------------------------------------
The installed app in D is already a real app on Android. If you want an .apk file to send
to riders, or to publish on Google Play:
   1. Open https://www.pwabuilder.com, enter https://app.atomswater.pk, click Start.
   2. Package for stores > Android > Generate. Use a package id such as pk.atomswater.rider.
   3. Download the zip. Keep the signing key file it contains safe: you need it for updates.
   4. In the zip, assetlinks.json shows "package_name" and "sha256_cert_fingerprints".
      Put them in backend\.env:
         ANDROID_PACKAGE=pk.atomswater.rider
         ANDROID_SHA256=AB:CD:...   (the fingerprint, as shown)
      then run restart_server.bat. This lets the app open without an address bar.
   5. Send the .apk to riders (they allow "Install unknown apps" once), or upload the
      .aab file to Google Play.


F. SAFETY CHECKLIST BEFORE GIVING THE ADDRESS TO STAFF
------------------------------------------------------
- 5_check_go_live.bat shows no red items (no demo passwords such as owner12345).
- Settings > Access > Security: turn on two-step sign-in at least for Admins.
- Each rider has his own username; deactivate staff who leave (Settings > Users).
- Backups are on (4_setup_backups.bat).
- The shop computer stays on and connected while riders work.
