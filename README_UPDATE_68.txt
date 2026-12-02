Update 68.4 - Urdu (اردو) for the web screens
==========================================
* English / اردو switch: on the sign-in page, in the menu (computer and phone), in the customer
  app (sign-in page and "Me"), in the rider screen and on the app download page.
  Each person chooses on their own computer or phone; it is remembered in that browser.
* In Urdu the screens turn right-to-left and use the Jameel Noori Nastaleeq font.
  Amounts show as "1,250 روپے". Names, phone numbers and invoice numbers stay as typed.
* Receipts, bills, statements and settlements print in Urdu when Urdu is chosen.
  WhatsApp bill messages and the customer-app invitation are sent in Urdu too.
* Excel export of reports uses Urdu column names in Urdu.

Font: Computers with Jameel Noori Nastaleeq installed use it at once. For phones and other
computers, copy JameelNooriNastaleeq.ttf into  frontend\public\fonts\  and run the update again
(until then Urdu shows in the built-in Noto Nastaliq Urdu font).

Install: same as always - put this zip next to update.bat and run update.bat.
The update installs one new screen package (the Urdu font) the first time; needs internet once.

68.2: charts on the Dashboard no longer overlap names and values in Urdu.
68.3: invoice numbers and phone numbers stay in one piece inside Urdu text.
68.4: the app download page (/app/) uses Jameel Noori Nastaleeq for Urdu too.
