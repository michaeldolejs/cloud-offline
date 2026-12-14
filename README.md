# Cloud Offline

Mac appka, která ukáže, co máš z Dropboxu a Google Drive staženého v Macu (offline), kolik to zabírá místa na disku, a umí soubory přepnout na „jen online“ nebo je stáhnout.

- Zdroják: `app/CloudOffline.swift`, `app/SelfUpdate.swift`
- Sestavení: `app/build.sh` (sestaví do `app/build/`, nainstaluje do `~/Applications`)
- Na druhém Macu: poklepat na `app/build/Nainstalovat.command`, potom se appka aktualizuje sama.
- Offline/online pozná podle macOS příznaku `SF_DATALESS`.

Starší webová verze (Python server): `server.py`, `index.html`, `Cloud Offline.command`.
