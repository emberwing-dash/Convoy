# Offline Emergency QR

Status: implemented locally. Not committed. **The helper page is not published yet**, and scanning on real devices is not verified.

## What it is

The QR is a **link to one static page**. The rider's approved details are compressed into the link's `#fragment`:

```
https://joydip7.github.io/convoy-sos/#1.<base64url(deflate-raw(JSON))>
```

- **There is no server, database, token or lookup.** The page (`web/emergency/index.html`) is plain HTML, and its script unpacks the fragment in the browser and shows the details.
- **The fragment never reaches GitHub.** Browsers don't send the `#` part to the web host, and the page's CSP blocks every network request (`connect-src 'none'`).
- **The helper's phone needs internet once,** to load the page itself.
- **Convoy's own scanner reads the link fully offline.**
- **The page must be published before cameras can open it.** It isn't yet; that needs approval.

Code:

- Model, encoder, parser and local store: `Convoy/Services/EmergencyCard.swift`
- App UI: `Convoy/Screens/Safety/EmergencyQRView.swift`
- Page: `web/emergency/index.html`

### Why not a contact card (vCard)

The first offline version encoded a vCard. A camera then opens the Contacts app, not a designed page. The link-plus-fragment design gives a proper page while keeping the data only in the sticker.

## Payload schema, v1

```json
{"v":1,"n":"Asha Kumar","pn":"Asha","dob":"1994-03-02","b":"O+",
 "al":["Penicillin","Peanuts"],"ma":"?","co":["Asthma"],"me":"-","wa":["Pacemaker fitted"],"hi":[...],
 "c":[["Bina Kumar","Sister","+919800000001","+919800000009"],["Ravi","","+919800000002"]],
 "in":"Don't remove my helmet","cm":"Speaks Tamil, English","no":"...","rg":"India"}
```

**How values are written**

- A missing key means the field isn't provided.
- Lists are `"?"` for unknown, `"-"` for none known, or an array of items.
- Blood is `"O+"`, `"O-"`, `"O?"` (Rh unknown) or `"?"`.
- Contacts are `[name, relationship, phone, optional second phone]`, in priority order.

**Encoding:** keys are sorted (so the result is deterministic, which is how "out of date" is detected), then compressed with raw DEFLATE (Apple `COMPRESSION_ZLIB`, which matches the browser's `DecompressionStream("deflate-raw")`), then base64url. The fragment starts with the version number, e.g. `1.`.

**Not included:** a photo. It wouldn't fit in the code.

## Privacy and consent

- **Per-field switches.** On by default: name, blood, the medical lists except history, contacts, instructions, communication, region. **Off by default:** date of birth, medical history and notes.
- **Prefill:** on first use the editor is filled from the rider's Medical ID and SOS contacts. This is a local copy; the notes it copies stay switched off.
- **Warnings:** the editor's first section says anyone who scans or photographs the sticker can read everything on it.
- **Review:** the Review screen shows the exact text that will be encoded, the tappable numbers and the byte size.
- **Confirmation:** generating or replacing the QR needs a confirmation that explains printed stickers can't update themselves.
- **Storage:**
  - Kept only on this phone, as `Application Support/emergency-card.json` with iOS file protection.
  - Wiped on sign-out.
  - **Never sent to Supabase.**

## Capacity

- **Error correction:** level M.
- **Size limits:**
  - "Comfortable" means a link of 400 bytes or less.
  - The hard limit is 900 bytes; above it, the code isn't generated.
  - A typical card (name, blood group, one allergy, two contacts) is **176 bytes**.
  - The largest card tested is **898 bytes**. It went through a real QR image and the iOS QR detector and decoded back exactly.
- **Field limits:** name 60, item 80 (12 per list), text 200, notes 300, 5 contacts, phone `+` and 3–15 digits, no line breaks.
- **Over a limit:** generation is blocked and the field is named. Over the byte cap, the biggest fields are listed. **Nothing is ever truncated.**

## Lifecycle

- **Main actions:** generate → preview → Share (image) / Print (`UIPrintInteractionController`) → Edit → regenerate.
- **Out of date:** the stored QR text is compared with the current draft. If they differ, the screen shows an "Out of date" warning and says printed stickers still carry the old details.
- **Delete** removes the QR from the phone only. Printed stickers keep working.
- **No server state:** nothing to activate, deactivate or revoke.

## How Convoy's scanner works (offline)

- **Where:** "Scan an Emergency QR" on the Emergency QR screen. The Join-a-ride scanner also routes Emergency QRs to the same view.
- **What it does:** `EmergencyQRCodec.decode` gives one of four results:
  - `card` — shown with call buttons, a "provided by the rider, not verified" label, and Call 112;
  - `notConvoy` — the link must start with exactly the page address, otherwise nothing opens;
  - `unsupported(version)`;
  - `invalid(reason)`.
- **Untrusted input:**
  - The scanned text is capped at 4 KB, and decompression at 16 KB. A crafted "zip bomb" is rejected.
  - Every field's type and length is checked, and unknown keys are ignored.
  - Only valid numbers become `tel:` buttons, and nothing in the code is ever opened or run.

## The helper page

- **What it shows:**
  - a red header with the name;
  - blood group and age;
  - an "Important" card with warnings and instructions;
  - Call 112;
  - contacts with large Call buttons (the first is marked "call first");
  - medical details, with allergies as red chips;
  - other details;
  - India emergency numbers;
  - a "not verified" footer.
- **Errors:** if the code is invalid, a newer version, or the browser is too old, the page says so and still offers Call 112.
- **Safety:** all rider text is inserted as text, never HTML. The CSP allows only the page's own script (by hash) and blocks all network requests.
- **If you edit the page:** recompute the script hash in the CSP.

## Removed online architecture

**From the working tree** (the earlier server-backed design; none of it was ever deployed):

- `supabase/migrations/20261218000000_emergency_qr.sql`
- `supabase/functions/emergency-qr/`
- the old `web/emergency/index.html` (replaced by the static, no-server page)
- the online audit doc
- `EmergencyQR` / `QRTokenStore` (Keychain), and the `createQR` / `rotateQR` / `updateQR` code in `SafetyService.swift`

**Production check (read-only, 2026-12-18):**

- no `emergency_qr` table;
- no `emergency_qr_*` functions;
- no `sos_events.source` column;
- no `emergency-qr` Edge Function;
- no `joydip7/convoy-sos` repo.

**No production cleanup is needed.**

**Unchanged:** the SOS system (`sos_safety` migration, `raise_sos`, `resolve_sos`, notifications, emergency contacts, Medical ID).

**Separate, optional hardening (not prepared, needs approval):** production `anon` still holds the Supabase default table grants on `medical_ids` and `emergency_contacts`. Row-level security already blocks access, but revoking those grants would be defence in depth.

## Publishing the page (needs approval)

1. Create a public repo `joydip7/convoy-sos` containing only `index.html`, copied from `web/emergency/index.html`.
2. In Settings → Pages, set the source to `main` and `/ (root)`.
3. Open `https://joydip7.github.io/convoy-sos/#x`. It should show "Call 112 if someone is hurt".

If you'd rather use a different address, change `EmergencyQRCodec.pageBase` before printing any stickers: the address is part of every code.

## Still to verify on real devices

1. iPhone Camera, without Convoy installed: scan the sticker. It should open Safari, and the page should show all the details.
2. Android Camera or Google Lens (Pixel and Samsung): the same in Chrome.
3. The helper's phone offline: the page can't load. (Expected: the details are in the code, but a browser needs to load the page first.)
4. Convoy's own scanner in airplane mode: it reads the sticker fully.
5. Call a contact and call 112 from the page.
6. A random QR and a website QR in Convoy's scanner: "Not an Emergency QR", and nothing opens.
7. Low light, a 5 cm printed sticker, and a near-maximum (800+ byte) code printed at 6 cm.
8. After regenerating: the old sticker still shows the old details, the new one shows the new details.
9. Hindi or Tamil names on both platforms, and older browsers (iOS before 16.4 lacks `DecompressionStream`, so the page shows a "too old" message).
