---
name: l10n-iberian
description: >-
  Professional software localization for Iberian and Occitan languages in
  Digues: Spanish (es), Basque (eu), Galician (gl), and Aranese/Occitan (oc).
  Follows RAE/Fundéu, Euskaltzaindia/Librezale, RAG/Proxecto Trasno, and
  IEA-AALO/Lo Congrès.
---

# Localización ibérica y occitana (es, eu, gl, oc)

## Spanish (`es`) — RAE / Fundéu / Apple ES
- **Register**: concise neutral Spanish (`tú` for direct user prompts, imperative on buttons: *Guardar*, *Eliminar*, *Reenviar*, *Silenciar*, *Fijar*, *Archivar*, *Buscar*, *Cancelar*).
- **Terminology**: *cifrado de extremo a extremo* (not *encriptado*), *archivo adjunto* / *adjunto*, *copia de seguridad*, *borrador*, *confirmación de lectura*, *mensajes guardados*, *reintentar*.
- **Punctuation**: always include opening `¿` and `¡` in questions/exclamations; sentence case (never English Title Case).

## Basque (`eu`) — Euskaltzaindia / Librezale
- **Terminology**: *gorde* (save), *ezabatu* (delete), *birbidali* (forward), *erantzun* (reply), *mututu* / *isilarazi* (mute), *finkatu* (pin), *artxibatu* (archive), *eranskina* (attachment), *fitxategia* (file), *esteka* (link), *ezarpenak* (settings), *kontua* (account), *segurtasun-kopia* (backup), *bilatu* (search), *zirriborroa* (draft), *muturretik muturrerako zifraketa* (E2EE).
- Respect Basque ergative/absolutive cases and natural SOV word order with `%@` / `%lld` placeholders.

## Galician (`gl`) — RAG / Proxecto Trasno
- **Terminology**: *gardar*, *eliminar*, *reenviar*, *responder*, *silenciar*, *fixar*, *arquivar*, *anexo* / *adxunto*, *ficheiro*, *ligazón*, *axustes* / *configuración*, *conta*, *copia de seguridade*, *buscar*, *borrador*, *cifrado de extremo a extremo*.
- Avoid castellanisms (*archivo* -> *ficheiro*, *enlace* -> *ligazón*, *borrar* -> *eliminar*, *carpeta* -> *cartafol*).

## Aranese / Occitan (`oc`) — IEA-AALO / Lo Congrès
- Use normative Aranese Gascon orthography (`-a` feminine, `eth/era` articles, `enregistrar/sauvar`, `suprimir`, `tornar enviar`, `respóner`, `silenciar`, `fixar`, `archivar`, `fichièr`, `ligam`, `parametres/ajustaments`, `compde`, `còpia de seguretat`, `cercar`, `borrolhon`, `chifrat de cap a cap`).
- Keep consistent terminology across the catalog; preserve `Digues` and all format specifiers.
