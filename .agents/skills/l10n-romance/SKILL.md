---
name: l10n-romance
description: >-
  Professional software localization for Romance languages in Digues: French
  (fr), Italian (it), Portuguese (pt), and Romanian (ro), following Apple
  platform glossaries and native typographic rules.
---

# Romance Localization (fr, it, pt, ro)

## French (`fr`) — Apple FR / Académie française
- **Typography**: use narrow no-break space (`\u202F`) or non-breaking space (`\u00A0`) before `:`, `;`, `?`, `!` where natural; sentence case.
- **Terminology**: *Enregistrer*, *Supprimer*, *Transférer* (forward), *Répondre*, *Couper le son* / *Mettre en sourdine*, *Épingler*, *Archiver*, *Pièce jointe*, *Fichier*, *Lien*, *Réglages*, *Compte*, *Sauvegarde*, *Rechercher*, *Brouillon*, *Chiffrement de bout en bout* (never *cryptage*), *Autocollant*.

## Italian (`it`) — Apple IT
- **Terminology**: *Salva*, *Elimina*, *Inoltra*, *Rispondi*, *Silenzia*, *Fissa*, *Archivia*, *Allegato*, *File*, *Link*, *Impostazioni*, *Account*, *Backup*, *Cerca*, *Bozza*, *Crittografia end-to-end*, *Adesivo*.
- Sentence case; natural informal *tu* for user instructions.

## Portuguese (`pt`) — Apple PT
- **Terminology**: *Salvar* / *Guardar* (keep consistent with existing catalog), *Apagar* / *Excluir*, *Encaminhar* / *Reencaminhar*, *Responder*, *Silenciar*, *Fixar*, *Arquivar*, *Anexo*, *Arquivo* / *Ficheiro*, *Link* / *Ligação*, *Ajustes* / *Definições*, *Conta*, *Backup* / *Cópia de segurança*, *Buscar* / *Pesquisar*, *Rascunho*, *Criptografia de ponta a ponta*.
- Match the existing variant already established in `Localizable.xcstrings` so tone and vocabulary stay uniform.

## Romanian (`ro`) — Apple RO
- **Diacritics**: always use proper comma-below `ș`/`ț` (U+0219/U+021B), never cedilla `ş`/`ţ`.
- **Terminology**: *Salvează*, *Șterge*, *Redirecționează*, *Răspunde*, *Dezactivează sunetul*, *Fixează*, *Arhivează*, *Atașament*, *Fișier*, *Link*, *Configurări*, *Cont*, *Backup*, *Caută*, *Ciornă*, *Criptare end-to-end*.
- Preserve `Digues` and all format specifiers (`%@`, `%lld`, `%1$@`).
