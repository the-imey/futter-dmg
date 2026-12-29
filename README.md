# FUtter

FUtter یک اپلیکیشن دسکتاپ تبدیل گفتار به متن برای macOS و Windows است، با پردازش کاملاً روی دستگاه و آفلاین. صدای شما به هیچ سرور یا سرویسی ارسال نمی‌شود؛ مدل‌ها داخل نصب‌کننده هستند و چیزی در زمان اجرا دانلود نمی‌شود.

- موتور تشخیص گفتار: [tinyasr](https://github.com/dkaraush/tinyasr) (Rust) با مدل `en-fa` (فارسی + انگلیسی) از [TelegramMessenger/TinyASR](https://huggingface.co/TelegramMessenger/TinyASR)
- پوسته‌ی دسکتاپ: Tauri 2 + رابط کاربری سبک بدون فریم‌ورک (HTML/CSS/JS ساکن)
- لایسنس پروژه: GPL-3.0 (فایل [LICENSE](LICENSE))

## رفتار اپ

1. در هر برنامه‌ای روی یک فیلد متنی، شورتکات را نگه می‌دارید (پیش‌فرض: macOS `Control+Option+Space`، Windows `Ctrl+Alt+Space`).
2. پنجره‌ی شناور کپسولی وسط-پایین صفحه، روی بقیه‌ی پنجره‌ها ظاهر می‌شود و فوکوس را از برنامه‌ی فعال نمی‌گیرد.
3. متن پیش‌نمایش هنگام صحبت، زنده در باکس شیشه‌ای بالای کپسول نمایش داده می‌شود (وسط‌چین، راست‌به‌چپ/ترکیبی، حداکثر ۳ خط و خط‌های جدیدتر دیده می‌شوند) و میله‌های سفید کپسول با شدت واقعی صدای میکروفون (RMS) حرکت می‌کنند.
4. با رها کردن شورتکات، کل صدای ضبط‌شده در **second pass** با `tinyasr::Transcription` (full-context، beam 4) روی کل صدا پردازش می‌شود، متن نهایی در همان فیلد Paste می‌شود و پنجره محو می‌شود.
5. محتوای قبلی کلیپ‌بورد (متن یا تصویر) پس از Paste برگردانده می‌شود.
6. اگر Paste ممکن نباشد (مثلاً دسترسی Accessibility در مک داده نشده)، متن در کلیپ‌بورد می‌ماند و پیام کوتاه «متن در کلیپ‌بورد ماند» نشان داده می‌شود.

سایر بخش‌ها:

- **راه‌اندازی اولیه (یک صفحه):** انتخاب شورتکات با فشردن کلیدهای جدید، هشدار تداخل با سیستم/برنامه‌های دیگر (با ثبت واقعی hotkey و پیام خطا)، و گرفتن مجوزهای میکروفون و Accessibility (در مک) با توضیح کوتاه. بدون دسترسی Accessibility هم می‌توان ادامه داد؛ در این حالت متن در کلیپ‌بورد می‌ماند.
- **History:** همه‌ی متن‌ها با تاریخ و ساعت (تقویم فارسی)، جدیدترین بالا. کلیک روی متن آن را کپی می‌کند و «کپی شد» نشان می‌دهد. حذف تکی و پاک کردن همه (با تأیید). ذخیره‌سازی فقط در `appDataDir` روی همین دستگاه (`history.json`، `settings.json`).
- **Settings:** تغییر شورتکات، Start at login (پیش‌فرض روشن)، انتخاب میکروفون، بروزرسانی فهرست دستگاه‌ها.
- **پس‌زمینه:** اجرا هنگام ورود به سیستم با آرگومان `--autostart` بی‌صدا و بدون باز شدن پنجره؛ آیکون System Tray در ویندوز و Menu Bar در مک با گزینه‌های «باز کردن» و «خروج»؛ بستن پنجره‌ی اصلی اپ را نمی‌بندد.
- **ظاهر:** تیره، مینیمال و شیشه‌ای. در macOS 26+ از افکت واقعی Liquid Glass (`LiquidGlassRegular`) و در نسخه‌های قدیمی‌تر از متریال HUD استفاده می‌شود؛ در ویندوز Mica Dark. فونت مک از SF Pro Rounded / SF Arabic Rounded سیستم است و در ویندوز Nunito (انگلیسی) و Vazirmatn (فارسی) داخل اپ قرار دارند.

## معماری

```
ui/                         رابط کاربری ساکن (index.html، app.js، styles.css، float.*، فونت‌ها)
src-tauri/
  src/main.rs               نقطه‌ی ورود
  src/lib.rs                پنجره‌ها، Tray، شورتکات سراسری، پیکربندی ضبط، paste و رویدادها
  src/engine.rs             بارگذاری مدل‌ها، streaming، second pass، تشخیص زبان (tinylid)
  src/audio.rs              ضبط با cpal، میکس به mono و resample به ۱۶ کیلوهرتز
  src/paste.rs              کلیپ‌بورد و Paste مصنوعی (enigo) + بازگردانی کلیپ‌بورد
  src/store.rs              settings.json و history.json
  resources/models/         مدل‌های gz داخل نصب‌کننده
  tauri.conf.json           پنجره‌ها، باندل dmg/nsis/msi و منابع
  Info.plist                NSMicrophoneUsageDescription و LSUIElement
.github/workflows/build.yml ساخت dmg برای macOS (arm64 و x64) و exe برای Windows + انتشار dmgها در Release تستی
```

### چرا streaming و second pass جدا هستند؟

- **streaming:** هر نشست `tinyasr::Session` فقط یک زبان می‌گیرد. برای پیش‌نمایش زنده با beam=1 و ورودی‌های ۴۰ میلی‌ثانیه‌ای اجرا می‌شود.
- **زبان ترکیبی فارسی/انگلیسی:** مدل `en-fa` هر دو زبان `fa` و `en` را دارد ولی هر تشخیص فقط یکی را می‌پذیرد. مدل `tinylid` (۴ مگابایت، همراه tinyasr) فقط روی بخش‌های گفتاری صدای ضبط‌شده اجرا می‌شود: در آستانه‌های ۱، ۲ و ۵ ثانیه‌ی گفتار، اگر زبان با اطمینان تغییر کرد، نشست streaming با زبان جدید ساخته و کل صدای تا این لحظه در آن replay می‌شود؛ در پایان هم اگر تشخیص نهایی مطمئن باشد، second pass با آن زبان اجرا می‌شود.
- **second pass:** متن نهایی از `tinyasr::Transcription::new(&models, lang, 4)` روی کل صدای ضبط‌شده می‌آید (پنجره‌ی لغزان، حافظه‌ی کم، دقت بالاتر). متن streaming فقط پیش‌نمایش است و فقط اگر second pass خطا بدهد یا خالی باشد به‌عنوان جایگزین استفاده می‌شود.

### APIهای tinyasr که استفاده شده‌اند

پیش از پیاده‌سازی، `README.md` و `include/tinyasr.h` و `include/tinylid.h` مخزن tinyasr کامل خوانده شدند. از API Rust (همان کتابخانه، نسخه‌ی ۱۰) استفاده می‌شود:

- `Models::load_file(en-fa.tzf, silero_vad.onnx)`، `set_para_file(tinypar.tpar)`، `set_threads`
- `Session::new(&models, lang, Options { beam: 1, .. })`، `push(&[f32])`، `finish()` و رویدادهای `commit` / `replace` / `partial`
- `Transcription::new(&models, lang, 4)`، `push`، `finish`، `next()` برای second pass
- `lid::Model::from_file(tinylid.bin)`، `set_vad`، `speech_ranges`، `detect(audio, &["fa", "en"])`
- صدا همیشه mono float32 با نرخ ۱۶ کیلوهرتز در بازه‌ی `[-1, 1]` است؛ ورودی میکروفون با یک resampleer پنجره‌ای sinc به این فرمت تبدیل می‌شود.

مدل‌ها به‌صورت gzip داخل منابع باندل می‌شوند و در اولین اجرا یک بار در `appDataDir/models` باز می‌شوند (بدون هیچ دانلودی).

## ساخت و اجرا

پیش‌نیازها:

- Rust پایدار (حداقل ۱٫۸۵؛ tinyasr از edition 2024 استفاده می‌کند)
- Tauri CLI نسخه‌ی ۲: `cargo install tauri-cli --version "^2" --locked`
- macOS: Xcode Command Line Tools؛ Windows: MSVC Build Tools و WebView2 (روی ویندوز ۱۰/۱۱ معمولاً از قبل نصب است)
- آیکون‌ها از `assets/icon.svg` ساخته می‌شوند و در git نیستند؛ یک بار قبل از build اجرا کنید:

```bash
cargo tauri icon assets/icon.svg
```

اجرای توسعه:

```bash
cargo tauri dev
```

ساخت نصب‌کننده‌ها:

```bash
cargo tauri build
# macOS:   src-tauri/target/release/bundle/dmg/*.dmg
# Windows: src-tauri/target/release/bundle/nsis/*.exe  و  src-tauri/target/release/bundle/msi/*.msi
```

یا از GitHub Actions استفاده کنید: workflow «Build installers» (`.github/workflows/build.yml`) با push روی `main`، `workflow_dispatch` یا push تگ `v*` اجرا می‌شود:

- دو dmg مک (`FUtter-macos-arm64.dmg` برای Apple Silicon و `FUtter-macos-x64.dmg` برای Intel) در Release پیش‌انتشار با تگ `test-build` منتشر می‌شوند.
- نصب‌کننده‌ی ویندوز با نام `FUtter-windows-x64.exe` (NSIS) به‌عنوان artifact با نام `FUtter-windows-x64` در همان اجرای workflow آپلود می‌شود.

buildها امضاشده نیستند؛ در مک اولین بار پس از باز کردن dmg، روی FUtter راست‌کلیک کنید و Open را بزنید (یا `xattr -dr com.apple.quarantine /Applications/FUtter.app`). برای توزیع عمومی باید Developer ID / کد امضای ویندوز و notarization اضافه شود. اگر از hardened runtime در مک استفاده می‌کنید، entitlement مربوط به `com.apple.security.device.audio-input` را هم اضافه کنید.

### تست‌های واحد

```bash
cargo tauri icon assets/icon.svg   # اگر یک بار اجرا نشده است
cd src-tauri
cargo test
```

تست‌ها عبارت‌اند از: اتصال کلمات و پاراگراف‌ها، رویدادهای پیش‌نمایش، طول و کیفیت resampleer برای ۴۸k و ۴۴٫۱k به ۱۶k، و سطح RMS. این تست‌ها به مدل یا میکروفون نیاز ندارند.

## آزمون مرحله‌ای روی دستگاه واقعی

این پروژه در محیطی بدون shell نوشته شده، بنابراین مراحل زیر باید بعد از build روی مک/ویندوز واقعی اجرا شوند:

1. **تبدیل یک فایل صوتی فارسی به متن:** بدون نیاز به رابط گرافیکی، از همان موتور روی یک WAV فارسی استفاده کنید:

   ```bash
   cargo run --release --manifest-path src-tauri/Cargo.toml --example transcribe_file -- /path/to/persian.wav fa
   ```

   مدل‌های باندل‌شده در `src-tauri/target/futter-test-models` باز می‌شوند، زبان با tinylid تشخیص داده می‌شود و متن نهایی با second pass چاپ می‌شود. WAV باید ۱۶ بیتی PCM یا ۳۲ بیتی float باشد (هر نرخ نمونه‌برداری و mono/stereo).
2. **ضبط میکروفون و پیش‌نمایش زنده:** اپ را باز کنید، در راه‌اندازی اولیه میکروفون را فعال کنید، شورتکات را نگه دارید و فارسی صحبت کنید؛ باید کپسول با میله‌های متحرک ظاهر شود و متن در باکس شیشه‌ای بالا بیاید (حداکثر ۳ خط).
3. **شورتکات و Paste:** در TextEdit یا Notepad یک متن قبلی را کپی کنید، شورتکات را نگه دارید، صحبت کنید و رها کنید؛ متن باید در فیلد مقصد Paste شود و کلیپ‌بورد قبلی برگردد. سپس Accessibility را در مک غیرفعال کنید و دوباره تست کنید: متن باید در کلیپ‌بورد بماند و پیام کوتاه نشان داده شود.
4. **رابط کاربری، History و Tray:** چند متن بسازید؛ آیتم‌ها باید جدیدترین بالا با تاریخ و ساعت باشند. روی یکی کلیک کنید («کپی شد»)، یکی را حذف کنید و همه را پاک کنید. پنجره را ببندید (اپ باید در Tray/Menu Bar بماند)، «باز کردن» و «خروج» را امتحان کنید، و پس از restart سیستم اجرای بی‌صدا را بررسی کنید.
5. **نصب‌کننده‌ها:** dmg مک و exe ویندوز را از CI یا build محلی بگیرید، نصب کنید، اپ را روی دستگاهی بدون اینترنت اجرا کنید و یک تبدیل کامل انجام دهید تا مطمئن شوید مدل از منابع باندل‌شده بارگذاری می‌شود.

## لایسنس و اعتبارها

- کد این پروژه زیر **GPL-3.0** منتشر می‌شود؛ فایل کامل در [LICENSE](LICENSE) است.
- مخزن tinyasr در آخرین کامیت خود (`ded454f`، ۲۹ دسامبر ۲۰۲۶) لایسنسش را از GPL-3.0 به **Apache-2.0** تغییر داده است. پروژه‌ی FUtter طبق درخواست، GPL-3.0 است و tinyasr در همین کامیت (سازگار با GPLv3) مصرف می‌شود. جزئیات در [NOTICE.md](NOTICE.md).
- مدل `en-fa.tzf.gz`: منبع اصلی در Hugging Face ([TelegramMessenger/TinyASR](https://huggingface.co/TelegramMessenger/TinyASR)) است؛ در زمان ساخت این پروژه دانلود از Hugging Face تایم‌اوت داد و همان فایل (۳۰٬۱۱۱٬۶۳۱ بایت) از آینه‌ی رسمی `models/` در مخزن GitHub خود tinyasr برداشته شد. مدل‌های `silero_vad.onnx.gz`، `tinypar.tpar.gz` و `tinylid.bin.gz` هم از همان مخزن‌اند.
- Silero VAD: MIT · YODAS v3: CC BY 3.0 · فونت‌ها: Nunito و Vazirmatn تحت SIL Open Font License 1.1.
