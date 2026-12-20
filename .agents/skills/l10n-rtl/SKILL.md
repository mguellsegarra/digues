---
name: l10n-rtl
description: >-
  Professional software localization and RTL quality checks for Arabic (ar) and
  Persian/Farsi (fa) in Digues. Covers Modern Standard Arabic, full 6-form CLDR
  plurals, Persian ZWNJ (half-space), RTL punctuation, and iOS RTL layout checks.
---

# RTL Localization (ar, fa)

## Arabic (`ar`) — Modern Standard Arabic / Apple AR
- **CLDR Plurals** (all 6 forms required on plural keys: `zero`, `one`, `two`, `few`, `many`, `other`):
  - `zero`: *لا توجد رسائل* / *0 رسائل* (as appropriate for context)
  - `one`: *رسالة واحدة* / *عضو واحد* / *ملصق واحد*
  - `two`: *رسالتان* / *عضوان* / *ملصقان* (natural Arabic dual!)
  - `few` (3–10): *%lld رسائل* / *%lld أعضاء* / *%lld ملصقات*
  - `many` (11–99): *%lld رسالة* / *%lld عضوًا* / *%lld ملصقًا*
  - `other` (100+): *%lld رسالة* / *%lld عضو* / *%lld ملصق*
- **Terminology**:
  - Save: *حفظ* | Delete: *حذف* | Forward: *إعادة توجيه* | Reply: *رد* | Mute: *كتم الصوت* | Pin: *تثبيت* | Archive: *أرشفة*
  - Attachment: *مرفق* | File: *ملف* | Link: *رابط* | Settings: *الإعدادات* | Account: *الحساب* | Backup: *النسخ الاحتياطي*
  - Search: *بحث* | Draft: *مسودة* | Sticker: *ملصق* | Voice message: *رسالة صوتية* | End-to-end encrypted: *مشفّر من طرف إلى طرف* (or *تشفير تام بين الطرفين*) | Read receipt: *إيصال القراءة*
- **Punctuation**: use Arabic comma `،` and Arabic question mark `؟`. Keep `Digues` in Latin script.

## Persian / Farsi (`fa`) — Standard Persian / Apple FA
- **Half-space (ZWNJ, `\u200C`)**: mandatory for professional Persian typography!
  - Verbal prefixes: *می‌شود*, *می‌توانید*, *نمی‌تواند* (never space *می شود* or joined *میشود*)
  - Plural suffix *ها*: *پیام‌ها*, *گفتگوها*, *تنظیمات*, *فایل‌ها*, *برچسب‌ها* (with ZWNJ where letters would otherwise join)
  - Past participle + *است/اند*: *حذف‌شده*, *پین‌شده*, *بایگانی‌شده*
- **Terminology**:
  - Save: *ذخیره* | Delete: *حذف* | Forward: *هدایت* / *بازارسال* (consistent) | Reply: *پاسخ* | Mute: *بی‌صدا کردن* | Pin: *سنجاق کردن* | Archive: *بایگانی*
  - Attachment: *پیوست* | File: *فایل* | Link: *پیوند* / *لینک* (consistent) | Settings: *تنظیمات* | Account: *حساب کاربری* | Backup: *پشتیبان‌گیری*
  - Search: *جستجو* | Draft: *پیش‌نویس* | Sticker: *استیکر* / *برچسب* | Voice message: *پیام صوتی* | End-to-end encrypted: *رمزنگاری سرتاسری* | Relay: *سرور بازپخش* / *رله* (consistent)
- **Punctuation & digits**: use Persian comma `،` and Persian question mark `؟`. Keep format specifiers (`%@`, `%lld`, `%1$@`) ASCII and intact.

## RTL Verification
- Whenever adding or modifying screens, verify in Arabic (`ar`) on iOS Simulator that layout, chevrons, avatars, bubbles, composer controls, and truncation behave cleanly in RTL.
