---
name: l10n-asian
description: >-
  Professional software localization for Asian languages in Digues: Simplified
  Chinese (zh-Hans), Traditional Chinese (zh-Hant), Japanese (ja), Korean (ko),
  Indonesian (id), Vietnamese (vi), and Hindi (hi). Enforces regional Apple UI
  conventions and avoids cross-variant or literal calques.
---

# Asian Localization (zh-Hans, zh-Hant, ja, ko, id, vi, hi)

## Traditional Chinese (`zh-Hant`) — Taiwan / Hong Kong Apple UI
- **Never mechanically convert from `zh-Hans`**. Use authentic Traditional Chinese (TW/HK) software terms:
  - Message: **訊息** (not 消息)
  - Video: **影片** (not 視頻)
  - File: **檔案** (not 文件)
  - Contact: **聯絡人** (not 聯繫人)
  - Archive: **封存** (not 歸檔)
  - Network / Internet: **網路** (not 網絡 in TW, keep consistent)
  - Settings: **設定** (not 設置)
  - Link: **連結** (not 鏈接)
  - Copy: **拷貝** or **複製** (consistent)
  - Paste: **貼上** (not 粘貼)
  - Backup: **備份**
  - Proxy: **代理伺服器**
  - Relay: **轉發伺服器** / **中繼伺服器** (consistent)
  - Sticker: **貼圖** (not 貼紙)
  - End-to-end encrypted: **端對端加密**
- Use full-width Chinese punctuation (`，`, `。`, `：`, `？`, `…`) where appropriate.

## Simplified Chinese (`zh-Hans`) — Mainland Apple UI
- Terms: *消息*, *视频*, *文件*, *联系人*, *归档*, *设置*, *链接*, *拷贝/复制*, *粘贴*, *备份*, *贴纸*, *端到端加密*.

## Japanese (`ja`) & Korean (`ko`) — Apple JP / KR
- `ja`: concise polite UI register (*保存*, *削除*, *転送*, *返信*, *消音*, *ピン留め*, *アーカイブ*, *添付ファイル*, *設定*, *下書き*, *エンドツーエンド暗号化*, *スタンプ/ステッカー*). Avoid unnatural literal translations of English idioms.
- `ko`: concise polite UI (*저장*, *삭제*, *전달*, *답장*, *알림 끄기*, *고정*, *보관*, *첨부 파일*, *설정*, *임시 저장*, *종단간 암호화*, *스티커*). Watch Korean particles (`은/는`, `이/가`, `을/를`) after `%@` — prefer phrasing that avoids mismatched particles (e.g. `을(를)` or restructuring).

## Indonesian (`id`) — Apple ID / KBBI
- Natural, concise mobile Indonesian (not stiff formal bureaucratic phrasing):
  - *Simpan*, *Hapus*, *Teruskan* (forward), *Balas*, *Bisukan* (mute), *Sematkan* (pin), *Arsipkan*, *Lampiran*, *File* / *Berkas* (keep consistent), *Tautan*, *Pengaturan*, *Akun*, *Cadangan*, *Cari*, *Draf*, *Terenkripsi ujung ke ujung*, *Stiker*, *Pesan suara*.
- Sentence case; avoid English loanwords when clean Indonesian UI terms exist.

## Vietnamese (`vi`) — Apple VI
- Natural iOS/macOS Vietnamese:
  - *Lưu*, *Xóa*, *Chuyển tiếp* (forward), *Trả lời*, *Tắt tiếng* (mute), *Ghim* (pin), *Lưu trữ* (archive), *Tệp đính kèm*, *Tệp*, *Liên kết*, *Cài đặt*, *Tài khoản*, *Sao lưu*, *Tìm kiếm*, *Bản nháp*, *Mã hóa đầu cuối*, *Nhãn dán* (sticker), *Tin nhắn thoại*.
- Keep diacritics accurate and tone natural (never robotic word-for-word English order).

## Hindi (`hi`) — Devanagari / Apple HI
- Natural, readable modern Hindi UI (avoid overly archaic Sanskritized words where everyday Hindi tech terms are standard on iOS):
  - *सहेजें*, *हटाएं*, *फ़ॉरवर्ड करें* / *आगे भेजें*, *जवाब दें*, *म्यूट करें*, *पिन करें*, *आर्काइव करें*, *अटैचमेंट*, *फ़ाइल*, *लिंक*, *सेटिंग्स*, *खाता*, *बैकअप*, *खोजें*, *ड्राफ़्ट*, *एंड-टू-एंड एन्क्रिप्टेड*, *स्टिकर*, *वॉइस संदेश*.
- Use Devanagari purna viram (`।`) or clean sentence punctuation consistently; use positional specifiers (`%1$@`, `%2$@`) when Hindi SOV word order reorders arguments.
- Preserve `Digues` and all format specifiers.
