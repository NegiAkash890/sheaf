#!/usr/bin/env python3
"""Builds the golden stress-test folder (fictional person: Riya Kapoor, Bengaluru) and its answer key.
Text, CSV, JSON and Markdown files, PDFs with real text layers (one with the answer on page 3), images with
text (read by OCR) made here, plus stock photos copied from macOS by bench/golden/photos.sh."""
import json, os, shutil
from PIL import Image, ImageDraw, ImageFont
ROOT = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(os.path.dirname(os.path.dirname(ROOT)), "Fixtures/golden-folder")
os.makedirs(OUT, exist_ok=True)  # files are overwritten in place
FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"

def where(name):
    path = os.path.join(OUT, name); os.makedirs(os.path.dirname(path), exist_ok=True); return path

def txt(name, body): open(where(name), "w").write(body.strip() + "\n")

def pdf(name, pages):
    """A minimal PDF with a Helvetica text layer, one list of lines per page."""
    objs = ["<< /Type /Catalog /Pages 2 0 R >>", None, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
    kids = []
    for lines in pages:
        esc = lambda s: s.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
        stream = "BT /F1 11 Tf 50 760 Td 15 TL " + " ".join(f"({esc(l)}) '" for l in lines) + " ET"
        objs.append(f"<< /Length {len(stream)} >>\nstream\n{stream}\nendstream")
        cid = len(objs)
        objs.append(f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 3 0 R >> >> /Contents {cid} 0 R >>")
        kids.append(f"{len(objs)} 0 R")
    objs[1] = f"<< /Type /Pages /Kids [{' '.join(kids)}] /Count {len(kids)} >>"
    out, offs = "%PDF-1.4\n", []
    for i, o in enumerate(objs, 1):
        offs.append(len(out.encode("latin-1"))); out += f"{i} 0 obj\n{o}\nendobj\n"
    x = len(out.encode("latin-1"))
    out += f"xref\n0 {len(objs)+1}\n0000000000 65535 f \n" + "".join(f"{o:010d} 00000 n \n" for o in offs)
    out += f"trailer\n<< /Size {len(objs)+1} /Root 1 0 R >>\nstartxref\n{x}\n%%EOF\n"
    open(where(name), "wb").write(out.encode("latin-1"))

def img(name, lines, size=(1100, 1400), bg="white", fg="black", fs=34):
    im = Image.new("RGB", size, bg); d = ImageDraw.Draw(im); f = ImageFont.truetype(FONT, fs)
    y = 60
    for l in lines:
        d.text((60, y), l, font=f, fill=fg); y += int(fs * 1.5)
    im.save(where(name), quality=90)
    return im

R = "Rs."
# ---------- Goa trip
pdf("flight_eticket.pdf", [
    ["IndiGo  -  Electronic Ticket Itinerary", "Passenger: Ms Riya Kapoor", "PNR / Booking reference: K7XQ2M",
     "Flight 6E 5123   Bengaluru (BLR) to Goa Mopa (GOX)", "Date: Saturday 14 February 2026   Departs 06:10   Arrives 07:25",
     "Baggage: 15 kg check-in, 7 kg cabin", "Web check-in opens 48 hours before departure."],
    ["Return flight 6E 6418   Goa (GOX) to Bengaluru (BLR)", "Date: Tuesday 17 February 2026   Departs 21:40   Arrives 22:55",
     "Fare summary: base fare and taxes, total " + R + " 9,842", "Please carry a government photo ID to the airport."]])
img("IMG_4471.png", ["Booking confirmed", "Casa Azul Beach Resort", "Calangute, North Goa", "Check-in: Sat 14 Feb 2026",
    "Check-out: Tue 17 Feb 2026", "2 adults, 1 deluxe sea-view room", "Booking ID: HTL-88213", "Total paid: " + R + " 21,600",
    "Free cancellation until 10 Feb"], size=(1000, 900))
txt("packing.md", """# What to pack for the Goa trip
- Sunscreen SPF 50, sunglasses, a hat
- Two swimsuits, beach towel, flip-flops
- Light cotton shirts, one dress for the dinner at Fisherman's Wharf
- Power bank, charger, waterproof phone pouch for the Dudhsagar trip
- Mosquito repellent and basic medicines""")
txt("plan v2.txt", """Goa, day by day
Day 1 (Sat 14 Feb): land at Mopa 07:25, cab to Calangute, check in at Casa Azul, Baga beach in the evening.
Day 2: Fort Aguada and the lighthouse in the morning, Candolim beach, sunset cruise on the Mandovi.
Day 3: day trip to Dudhsagar falls by jeep, spice plantation lunch.
Day 4: Anjuna flea market, packing, flight home at 21:40.""")
txt("expenses (1).csv", """item,paid_by,amount_inr,split
Flights BLR-GOX return,Riya,9842,Riya
Casa Azul resort 3 nights,Meghna,21600,Riya+Meghna
Scooter rental 3 days,Riya,1500,Riya+Meghna
Dudhsagar jeep safari,Meghna,3200,Riya+Meghna
Dinner at Fisherman's Wharf,Riya,3480,Riya+Meghna
Sunset cruise Mandovi,Meghna,1600,Riya+Meghna""")
img("receipt_0091.jpg", ["FISHERMAN'S WHARF", "Panaji, Goa", "Table 12    14/02/2026 21:05", "Goan prawn curry      620",
    "Kingfish recheado     780", "Bebinca                 240", "Fresh lime soda x3   390", "Feni cocktail x2      700",
    "Subtotal             2730", "GST + service          750", "TOTAL       " + R + " 3,480", "Thank you, visit again!"], size=(900, 1300))
# ---------- Flat rental
filler = "This clause sets out the general obligations of the tenant and the landlord under this agreement."
pdf("agreement_final_FINAL.pdf", [
    ["RENTAL AGREEMENT", "Between Mr Suresh Rao (Landlord) and Ms Riya Kapoor (Tenant)", "Premises: Flat 3C, Lakeview Residency,",
     "12th Main, Indiranagar, Bengaluru 560038", "Term: 11 months from 1 March 2026", "Monthly rent: " + R + " 28,500 payable by the 5th",
     "Security deposit: " + R + " 1,50,000 (refundable)"],
    ["Clause 4: Maintenance", filler, "Minor repairs below " + R + " 2,000 are paid by the tenant.", filler],
    ["Clause 9: Pets", "Pets are permitted only with the landlord's prior written consent.", "A one-time pet deposit of " + R + " 10,000 applies.",
     "Clause 10: Notice period", "Either party may end the agreement with two months' written notice."]])
img("scan_2211.png", ["BESCOM", "Bangalore Electricity Supply Company", "ELECTRICITY BILL - JANUARY 2026", "Consumer: Riya Kapoor",
    "Account ID: 7823410956", "Address: Flat 3C, Lakeview Residency, Indiranagar", "Units consumed: 312 kWh",
    "Amount due: " + R + " 2,145", "Due date: 10/02/2026"], size=(1100, 1100), bg="#f4f1ea")
txt("Re_ geyser.txt", """From: Riya Kapoor
To: Suresh Rao
Subject: Re: geyser in the bathroom

Hi Mr Rao, the geyser in the main bathroom stopped heating again on Monday and is leaking near the valve.
Could you send the plumber this week? Happy to be home on Thursday evening. Thanks, Riya""")
txt("rent receipts.csv", """month,amount_inr,paid_on,mode,landlord
March 2026,28500,2026-03-04,UPI,Suresh Rao
April 2026,28500,2026-04-03,UPI,Suresh Rao
May 2026,28500,2026-05-05,UPI,Suresh Rao""")
txt("moving checklist.txt", """Moving into the Indiranagar flat
- Transfer BESCOM account to my name
- Book Packers for 28 Feb
- Update address with the bank and on Aadhaar
- Set up broadband, get a duplicate key made
- Photograph meter readings on day one""")
# ---------- Taxes
txt("itr notes.txt", """Income tax return, FY 2025-26 (AY 2026-27), old regime
- Salary as per Form 16 from Northbeam Analytics
- HRA exemption: rent paid 3,42,000 a year, landlord PAN needed as rent is above 1 lakh
- Section 80C fully used, 80D health insurance premium for parents
- File before 31 July 2026""")
txt("80C proofs.csv", """instrument,amount_inr,proof
ELSS mutual fund SIP,90000,statement
PPF contribution,40000,passbook
Life insurance premium,20000,receipt""")
txt("form16 summary.txt", """Form 16 summary - Northbeam Analytics Pvt Ltd
Employee: Riya Kapoor   Assessment year 2026-27
Gross salary 18,40,000. Standard deduction 50,000. TDS deducted 2,61,300.
Part B lists exemptions claimed under section 10 including HRA.""")
# ---------- Job search
txt("resume notes.md", """# Resume notes - Riya Kapoor
Data analyst at Northbeam Analytics (3 years): SQL, Python, Tableau, built the churn dashboard.
Targeting senior product analyst roles. Lead with the pricing experiment that lifted conversion by 12 percent.""")
txt("cover letter draft.txt", """Dear Hiring Manager,
I am applying for the Senior Product Analyst role at Brightwave. At Northbeam Analytics I built the churn dashboard
used by the leadership team and ran pricing experiments that lifted conversion by 12 percent.
I would love to bring that experience to Brightwave's growth team. Sincerely, Riya Kapoor""")
txt("interview prep.md", """# Brightwave - round 2 prep
Interviewer: Kabir Shah, Head of Product Analytics.
- Walk through the pricing experiment: hypothesis, sample size, result
- Questions to ask: how analysts work with product managers, what success looks like at six months
- Case practice: diagnose a 10 percent drop in weekly active users""")
pdf("offer.pdf", [["BRIGHTWAVE TECHNOLOGIES PVT LTD", "Offer of Employment", "Dear Riya Kapoor,",
    "We are pleased to offer you the position of Senior Product Analyst.", "Annual cost to company: " + R + " 24,00,000",
    "Joining date: 1 April 2026, Bengaluru office", "Please sign and return by 20 February 2026.", "Kabir Shah, Head of Product Analytics"]])
# ---------- Side project Kitebase
txt("prd.md", """# Kitebase - product requirements
Kitebase is a notes app that syncs offline-first across phone and laptop.
Goals: open in under one second, conflict-free sync, end-to-end encryption.
Owner: Arjun Mehta. Design: Neha Iyer.""")
txt("bug 412.txt", """Bug KB-412: app crashes during sync after editing the same note on two devices
Error code: E_SYNC_409 (version conflict). Steps: edit offline on phone and laptop, reconnect both.
Expected: both versions kept. Actual: crash on the laptop. Assigned to Arjun Mehta.""")
txt("standup notes.txt", """Kitebase standup, 12 January
Arjun Mehta: fixing KB-412 sync crash, adding conflict copies.
Neha Iyer: onboarding screens done, starting the settings redesign.
Blocker: need a test device with an old Android version.""")
txt("api.json", json.dumps({"service": "Kitebase sync API", "version": "1.3", "endpoints": [
    {"path": "/v1/notes", "method": "GET", "doc": "list notes changed since a cursor"},
    {"path": "/v1/notes/{id}", "method": "PUT", "doc": "update a note; returns 409 E_SYNC_409 on a version conflict"}]}, indent=1))
img("screenshot 2026-01-12.png", ["Kitebase  -  Debug console", "[12:04:51] Sync started (2 devices)",
    "[12:04:52] PUT /v1/notes/8812", "[12:04:52] HTTP 409 Conflict", "[12:04:52] Fatal error: E_SYNC_409",
    "version conflict on note 8812", "[12:04:52] App terminated"], size=(1400, 700), bg="#1e1e1e", fg="#e8e8e8", fs=32)
# ---------- Cooking
txt("Untitled 3.txt", """Paneer butter masala (serves 3)
250 g paneer, 2 tomatoes, 1 onion, 10 cashews, 2 tbsp butter, kasuri methi, cream.
Blend tomato, onion and cashews, cook in butter with spices, add paneer, finish with cream and methi.""")
txt("new doc.txt", """Masala chai for two
2 cups water, 1 cup milk, 2 tsp tea leaves, crushed ginger, 3 cardamom pods, a little cinnamon, sugar to taste.
Boil the water with the spices, add tea, then milk, simmer two minutes and strain.""")
txt("groceries.txt", """This week: paneer, tomatoes, onions, ginger, cardamom, milk, bananas, walnuts, flour, eggs, rice, dal""")
img("recipe card.jpg", ["Banana walnut cake", "3 ripe bananas, mashed", "100 g butter, melted", "150 g sugar, 2 eggs",
    "200 g flour, 1 tsp baking soda", "80 g chopped walnuts", "Bake at 180 C for 45 minutes", "Cool before slicing"],
    size=(1000, 1000), bg="#fff8e7")
# ---------- Running
txt("plan.csv", """week,mon,wed,sat_long_run_km,notes
1,easy 4km,intervals 5x400m,8,build base
2,easy 5km,tempo 5km,10,
3,easy 5km,intervals 6x400m,12,
4,rest,easy 5km,8,recovery week
5,easy 6km,tempo 6km,14,half marathon pace practice""")
txt("runs log.csv", """date,distance_km,time,avg_pace_min_km,avg_hr
2026-01-03,8.1,48:20,5:58,148
2026-01-07,5.0,27:45,5:33,152
2026-01-10,10.2,62:10,6:06,150""")
img("race_bib.png", ["TCS WORLD 10K", "BENGALURU 2026", "30417", "RIYA KAPOOR", "Wave B  -  Start 06:30"],
    size=(1200, 800), bg="#ffd23f", fs=60)
# ---------- Noise: should stay on their own
txt("wifi setup.txt", """Home router (TP-Link Archer C6): network name LakeviewHome, admin page 192.168.0.1.
Reset by holding the button for 10 seconds. The router password is on the sticker underneath.""")
txt("book notes.txt", """Notes on 'The Overstory': trees as characters, deep time, how slow change is hard to notice.""")
txt("car service.txt", """Honda City service due at 40,000 km or by March. Last service at Prime Honda, Koramangala.""")

# ---------- Edge cases: tricky files
import zipfile
shutil.copy(os.path.join(OUT, "flight_eticket.pdf"), os.path.join(OUT, "flight_eticket (1).pdf"))      # exact duplicate
txt("tax_2026.txt", """Chocolate mug cake for one: 4 tbsp flour, 3 tbsp sugar, 2 tbsp cocoa, 3 tbsp milk, 2 tbsp oil.
Mix in a mug and microwave for 90 seconds. Top with a spoon of ice cream.""")                                 # name says tax, it is a recipe
txt("मसाला डोसा.txt", """मसाला डोसा बनाने की विधि
चावल और उड़द दाल को रात भर भिगोएँ, पीसकर घोल बनाएँ और खमीर उठने दें।
आलू, प्याज, राई और करी पत्ते से मसाला बनाएँ। तवे पर पतला डोसा फैलाएँ और मसाला भरें।""")              # Hindi, Unicode name
txt("kal ka plan.txt", """kal subah plumber ko bulana hai, bathroom ka geyser phir se leak kar raha hai.
Suresh uncle ko bhi message karna hai rent ke baare mein.""")                                                # Hinglish, flat
txt("untitled.txt", "")                                                                                        # empty
txt("todo.txt", "call mom")                                                                                   # almost empty
txt("🏖️ beach run!!.txt", """Morning run on Candolim beach in Goa: 6 km at sunrise, easy pace, legs felt good after the flight.""")  # emoji name, Goa or running
im = img("/tmp/_tmp_receipt.png", ["RENT RECEIPT", "Received from Riya Kapoor", "Rs. 28,500 for June 2026", "Flat 3C, Lakeview Residency",
    "Signed: Suresh Rao", "Date: 04/06/2026"], size=(1000, 800), bg="#fbfaf5")
im.save(where("Scan 14-06-2026.pdf"))                        # scanned PDF, no text layer
im = img("/tmp/_tmp_rot.png", ["PRIME HONDA KORAMANGALA", "Service invoice SV-55102", "Honda City  KA05 MN 4471", "Oil and filter change",
    "Brake pads front", "Total: Rs. 7,850", "Next service: 50,000 km"], size=(1000, 900))
im.rotate(90, expand=True).save(where("IMG_9931.jpg"), quality=88)  # sideways photo of a bill
entries = []
for i in range(1, 61):
    entries.append(f"- 1.{i}: Improved note list scrolling, tuned the sync batch size and fixed minor layout issues on small phones ({i}).")
entries.insert(55, "- 1.56: Fixed KB-977, where attachments over 25 MB were silently dropped during sync. Thanks to the beta testers in Pune.")
txt("Kitebase/CHANGELOG.md", "# Kitebase changelog\n" + "\n".join(entries))                                     # long, the fact is near the end
txt("Kitebase/notes.txt", """Ideas for Kitebase v2: shared notebooks, a web clipper, and a calmer sync status icon.""")
txt("Goa/notes.txt", """Goa: try the bebinca at Mum's Kitchen, book the Dudhsagar jeep a day early, carry cash for the flea market.""")  # same file name, other topic
txt("Archive/2024/old resume.md", """# Riya Kapoor - resume (2024)
Junior data analyst at Northbeam Analytics: SQL, Excel, weekly reporting. Looking for analyst roles.""")       # older version
txt("Kitebase/sync_fix.swift", """// Handles E_SYNC_409 by keeping both versions of a note instead of crashing.
func resolveConflict(local: Note, remote: Note) -> [Note] {
    guard local.version != remote.version else { return [local] }
    return [local, remote.asConflictCopy()]
}""")                                                                                                          # code
with zipfile.ZipFile(where("Goa photos.zip"), "w") as z:
    z.writestr("readme.txt", "Photos from Goa, February 2026")                                                 # archive: name only
def docx(name, paras):
    body = "".join(f"<w:p><w:r><w:t xml:space=\"preserve\">{t}</w:t></w:r></w:p>" for t in paras)
    with zipfile.ZipFile(where(name), "w") as z:
        z.writestr("[Content_Types].xml", '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>')
        z.writestr("_rels/.rels", '<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>')
        z.writestr("word/document.xml", '<?xml version="1.0" encoding="UTF-8"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>' + body + '</w:body></w:document>')
docx("Negotiation points.docx", ["Brightwave offer: points to negotiate", "Ask for joining bonus of Rs. 1,50,000 to cover notice period buyout.",
     "Request hybrid work, three days in office.", "Confirm the ESOP vesting schedule with Kabir Shah."])          # Word file

n = sum(len(f) for _, _, f in os.walk(OUT))
print("made", n, "files in", OUT)
