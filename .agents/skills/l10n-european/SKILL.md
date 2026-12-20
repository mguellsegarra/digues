---
name: l10n-european
description: >-
  Professional software localization for Germanic, Slavic, and Turkish
  languages in Digues: German (de), Dutch (nl), Polish (pl), Ukrainian (uk),
  Russian (ru), and Turkish (tr). Covers authoritative terminology, Apple UI
  conventions, and full CLDR plural rules.
---

# European Localization (de, nl, pl, uk, ru, tr)

## German (`de`) — Duden / Apple DE
- Capitalize all nouns; use informal *du* (lowercase in UI); compound nouns without English-style spaces (*Sprachnachricht*, *Datensicherung*, *Lesebestätigung*).
- Terms: *Sichern*, *Löschen*, *Weiterleiten*, *Antworten*, *Stummschalten*, *Anheften*, *Archivieren*, *Anhang*, *Datei*, *Link*, *Einstellungen*, *Konto*, *Entwurf*, *Ende-zu-Ende-verschlüsselt*.

## Dutch (`nl`) — Taalunie / Apple NL
- Compound nouns written solid (*spraakbericht*, *leesbevestiging*, *eind-tot-eindversleuteling* / *end-to-end-versleuteling*, *contactverzoek*, *profielafbeelding*).
- Avoid English calques (*Verwijderen* not *Deleten*, *Doorsturen* for forward, *Dempen* for mute, *Vastmaken* for pin, *Archiveren*, *Bijlage*, *Bestand*, *Link*, *Instellingen*, *Account*, *Reservekopie*, *Zoeken*, *Concept*, *Bewaren*).
- Sentence case; polite concise *je/jij* tone matching Apple iOS NL.

## Polish (`pl`) — Apple PL
- **CLDR Plurals** (`one`, `few`, `many`, `other`):
  - `one`: 1 (*1 wiadomość*, *1 naklejka*, *1 członek*)
  - `few`: 2-4, 22-24, … (*%lld wiadomości*, *%lld naklejki*, *%lld członków*)
  - `many`: 0, 5-21, 25-31, … (*%lld wiadomości*, *%lld naklejek*, *%lld członków*)
  - `other`: decimals / fallback
- Terms: *Zachowaj* / *Zapisz*, *Usuń*, *Przekaż*, *Odpowiedz*, *Wycisz*, *Przypnij*, *Archiwizuj*, *Załącznik*, *Plik*, *Łącze* / *Link*, *Ustawienia*, *Konto*, *Kopia zapasowa*, *Szukaj*, *Wersja robocza*, *Szyfrowanie typu end-to-end*, *Naklejka*.

## Ukrainian (`uk`) & Russian (`ru`) — Apple UK / RU
- Full 4-form CLDR plurals (`one`, `few`, `many`, `other`) with exact grammatical agreement.
- Natural Apple UI terms (e.g. `uk`: *Зберегти*, *Видалити*, *Переслати*, *Відповісти*, *Вимкнути звук*, *Закріпити*, *Архівувати*, *Налаштування*, *Чернетка*; `ru`: *Сохранить*, *Удалить*, *Переслать*, *Ответить*, *Без звука*, *Закрепить*, *Архивировать*, *Настройки*, *Черновик*).

## Turkish (`tr`) — TDK / Apple TR
- **Agglutination & vowel harmony**: verify suffix harmony around `%@` and `%lld` (use apostrophe where needed for proper nouns, avoid awkward suffix collisions with `%@`).
- **Dotted/dotless I**: strictly distinguish `İ/i` and `I/ı`.
- Terms: *Kaydet*, *Sil*, *İlet* (forward), *Yanıtla*, *Sessize al*, *Sabitle*, *Arşivle*, *Ek*, *Dosya*, *Bağlantı*, *Ayarlar*, *Hesap*, *Yedekleme*, *Ara*, *Taslak*, *Uçtan uca şifreli*, *Çıkartma*, *Sesli mesaj*, *Okundu bilgisi*.
- Preserve `Digues` and all format specifiers.
