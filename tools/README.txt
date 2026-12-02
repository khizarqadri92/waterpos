WATER POS - GOING LIVE
======================

Run these once, in order, on the shop computer that will be the server
(double-click each .bat in this folder):

  1_setup_live_database.bat   New empty database for real business, first branch,
                              owner account, new secret passwords in backend\.env.
                              Your demo database is kept for practice.
  2_build_app.bat             Builds the screens so the server can show them.
  3_install_autostart.bat     Server starts with Windows (even before anyone signs in),
                              restarts if it stops, firewall opened for the shop network.
                              Shows the address to open on tills and phones.
  4_setup_backups.bat         Daily automatic backup to a folder you choose
                              (+ optional second copy on USB / another disk).
  5_check_go_live.bat         Checklist: tells you anything still missing.
  6_internet_access.bat       Optional: secure https address so riders can use the app on
                              mobile data, anywhere (Cloudflare Tunnel). See
                              README_internet_and_rider_app.txt.

Then sign in as the owner and add products, prices, staff and riders in Settings.

Everyday tools
  backup_now.bat              Make a backup right now.
  restore_backup.bat          Put back a backup (the current data is kept, not deleted).
  restart_server.bat          Restart the server.
  stop_server.bat             Stop the server.
  start_server_here.bat       Run the server in this window (for testing; closes with the window).
  diagnose_server.bat         Server does not start? Makes diagnose_report.txt with everything
                              needed to find out why (passwords hidden) and opens it.

Logs
  ..\logs\server_YYYY-MM.log  Server messages (look here if something does not start).
  <backup folder>\backup_log.txt

Updates keep working as before: download update_XX.zip, double-click ..\update.bat.
On the live system it also rebuilds the screens and restarts the server for you.
