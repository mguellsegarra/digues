---
name: l10n-ca
description: >-
  Professional Catalan (ca) software localization for Digues following
  Softcatalà (Guia d'estil, Recull de termes), TERMCAT (Cercaterm), and IEC
  normatives. Use whenever adding, editing, or auditing Catalan strings in
  Localizable.xcstrings, StockStrings.xcstrings, or InfoPlist.xcstrings.
---

# Localització al català (Softcatalà, TERMCAT, IEC)

Revisa i tradueix les cadenes de Digues com un localitzador professional de programari en català.

## Fonts de referència

1. **Softcatalà**: *Guia d'estil* i *Recull de termes* (prioritari per a interfícies d'usuari).
2. **TERMCAT (Cercaterm)**: terminologia oficial informàtica i de telecomunicacions.
3. **IEC (DIEC2 / GIEC)**: ortografia, morfologia, apostrofació i puntuació.
4. **Convencions d'Apple (iOS / macOS en català)** per a accions del sistema.

## Glossari obligatori per a Digues

| Anglès | Català recomanat | Evita |
| --- | --- | --- |
| Save | Desa | Guarda |
| Delete / Remove | Suprimeix / Elimina | Borra, esborra (per a elements d'interfície prefereix *Suprimeix*) |
| Forward (message) | Reenvia / Reexpedeix (coherent arreu; Digues: *Reenvia* en missatgeria o *Reexpedeix* si ja s'usa) | — |
| Reply | Respon | Contesta |
| Mute / Unmute | Silencia / Deixa de silenciar (o Activa el so) | Muteja |
| Pin / Unpin | Fixa / Desfixa | Ancora |
| Archive / Unarchive | Arxiva / Desarxiva | — |
| Attachment | Adjunt / Fitxer adjunt | Arxiu adjunt |
| File | Fitxer | Arxiu (excepte *arxiu comprimit* / *arxivar xat*) |
| Folder | Carpeta | — |
| Link | Enllaç | Link, vincle |
| Settings | Configuració / Ajustos (mantén coherència amb el terme ja usat a l'app) | Ajustaments |
| Account / Profile | Compte / Perfil | Compta |
| Backup | Còpia de seguretat | Backup, recolzament |
| Search | Cerca | Busca |
| Edit | Edita | — |
| Share | Comparteix | — |
| Copy | Copia | — |
| Paste | Enganxa | Pega |
| Send | Envia | — |
| Draft | Esborrany | Borrador |
| Sticker | Adhesiu | Sticker, pegatina |
| Emoji | Emoji | — |
| Voice message | Missatge de veu | Nota de veu (si l'original diu *Voice message*) |
| End-to-end encrypted | Xifrat d'extrem a extrem | Encriptat |
| Relay | Servidor de retransmissió / Repetidor (mantén coherència a tota l'app) | — |
| Proxy | Servidor intermediari / Proxy | — |
| Read receipt | Confirmació de lectura | Acusament de lectura |
| Typing… | Està escrivint… | Escribint |
| Online / Offline | En línia / Sense connexió | Online / Offline |
| Cancel | Cancel·la | Cancela |
| Close | Tanca | — |
| Done | Fet / D'acord | Llest |
| Retry | Torna-ho a provar | Reintenta |
| Loading… | S'està carregant… / Carregant… (Softcatalà prefereix *S'està carregant…* en frases i infinitiu/gerundi breu en etiquetes) | — |

## Regles d'estil (Softcatalà)

- **Tractament**: segona persona del singular (*tu*) o impersonal en instruccions breus; no barregis *tu* i *vostè* ni *vosaltres*.
- **Ordres i botons**: imperatiu en segona persona del singular (*Desa*, *Suprimeix*, *Envia*, *Cancel·la*, *Comparteix*, *Cerca*), no infinitiu (*Desar*, *Suprimir*).
- **Majúscules**: estil d'oració (*sentence case*), no *Title Case* a l'anglesa (*Missatges desats*, no *Missatges Desats*).
- **Apostrofació i contraccions**: vigila `l'`, `d'`, `n'`, `s'`, `al`, `del`, `pel`, `als`, `dels`, `pels` (p. ex. `l'enllaç`, `d'extrem a extrem`, `l'usuari`, `la imatge`, `de la imatge`).
- **Ela geminada**: `cancel·la`, `instal·la`, `col·lecció`, `enllaç` (sense punt volat).
- **Puntuació**: punts suspensius tipogràfics `…` (un sol caràcter), cometes rectes o tipogràfiques coherents amb el catàleg, signe d'interrogació només al final (`?`, mai `¿`), signe d'exclamació només al final (`!`, mai `¡`).
- **Calcs a evitar**: *xatejar* -> *conversar / enviar missatges*; *chequejar* -> *comprovar*; *loguejar* -> *iniciar sessió*; *setejar* -> *definir / configurar*; *resetejar* -> *restablir*; *clicar/fer clic* (a iOS: *toca*; a Mac: *fes clic*).
- **Intocables**: mantén **Digues** sense traduir, conserva tots els especificadors (`%@`, `%lld`, `%1$@`) i no anomenis mai altres aplicacions de missatgeria.
