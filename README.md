<p align="center">
  <strong><a href="#فارسی">فارسی</a></strong> &nbsp;|&nbsp; <a href="#english">English</a>
</p>

<div dir="rtl" id="فارسی">

# Purge

یک ابزار بومی، سبک و امن برای macOS (ساخته‌شده با SwiftUI) که هنگام حذف یک برنامه، علاوه بر خودِ `.app`، تمام فایل‌های باقی‌مانده، سرویس‌های پس‌زمینه، کش‌ها و تنظیمات مرتبط با آن را شناسایی، پیش‌نمایش و به‌طور کامل پاک‌سازی می‌کند.

## ویژگی‌ها

- **اسکن عمیق فایل‌های باقی‌مانده**: بررسی `Info.plist`، شناسه تیم (Team ID)، دسترسی‌های `application-groups` و `keychain-access-groups`، مسیرهای `~/Library` و `/Library`، پوشه‌های موقت و کش Darwin، میان‌برهای CLI در `/usr/local/bin` و `/opt/homebrew/bin`، فایل‌های `LaunchAgents` / `LaunchDaemons` (شامل `AssociatedBundleIdentifiers`)، ابزارهای `PrivilegedHelperTools`، رسیدهای نصب `pkgutil`، آیتم‌های ورود (Login Items) و همچنین بررسی اختیاری دات‌فایل‌ها و متادیتای Keychain.
- **تطبیق امن و جلوگیری از حذف اشتباه**:
  - دسته‌بندی میزان اطمینان (`Exact`، `Likely`، `Low / Review`) همراه با نمایش دلیل تطبیق برای هر مورد.
  - **محافظت از پوشه‌های مشترک سازندگان**: در صورت نصب بودن چند برنامه از یک سازنده (Team ID یا پیشوند مشترک)، پوشه والد مشترک به‌صورت پیش‌فرض بدون تیک باقی می‌ماند و فقط زیرپوشه‌های اختصاصی برنامه انتخاب می‌شوند.
  - عدم دست‌کاری برنامه‌های سیستمی اپل (`com.apple.*` و `/System/*`)، خودِ Purge، پوشه‌های والد `Library` و مقصد لینک‌های نمادین (Symlinks).
  - نمایش هشدار فقط‌خواندنی برای System Extensionهای فعال macOS.
- **فرآیند حذف ۷ مرحله‌ای و شفاف**:
  1. بستن آرام برنامه و پروسه‌های کمکی (و `SIGKILL` در صورت عدم پاسخ پس از ۳ ثانیه)
  2. متوقف و خارج کردن `LaunchAgents` و حذف آیتم‌های ورود قدیمی
  3. پاک‌سازی کش `cfprefsd` با `defaults delete` برای جلوگیری از بازنویسی تنظیمات حذف‌شده
  4. حذف فایل‌های کاربری (با پشتیبانی از **حذف دائمی**، **انتقال به سطل زباله**، **اجرای آزمایشی / Dry Run** و حذف اختیاری از طریق `brew uninstall --cask`)
  5. درخواست **یک‌باره** رمز مدیر سیستم برای پاک‌سازی موارد تحت `/Library`، `LaunchDaemons` و `pkgutil --forget` (بدون ساخت فایل اسکریپت موقت، با اعتبارسنجی دقیق مسیرها)
  6. بازنشانی اختیاری مجوزهای حریم خصوصی (`tccutil reset All`)، حذف از Launch Services (`lsregister -u`) و حذف اختیاری موارد انتخاب‌شده از Keychain
  7. بررسی نهایی پس از حذف و امکان خروجی گرفتن از گزارش با فرمت `.txt` یا `.json`
- **اسکنر فایل‌های یتیم (Orphaned Leftovers)**: یافتن فایل‌های باقی‌مانده در `~/Library` که برنامه اصلی آن‌ها قبلاً حذف شده است.
- **پشتیبانی از Drag & Drop**: هر فایل `.app` خارج از `/Applications` را می‌توانید روی پنجره یا آیکون برنامه در Dock رها کنید تا بررسی و حذف شود.
- **بدون وابستگی خارجی**: پیاده‌سازی کامل با Swift 6، SwiftUI، AppKit و `Security.framework`.

## پیش‌نیازها

- macOS 15.0 یا بالاتر
- Xcode یا Command Line Tools اپل با Swift 6

> **نکته برای کاربران Command Line Tools در macOS 27 (بدون Xcode):** چون `libSwiftUIMacros.dylib` همراه Command Line Tools ارائه نمی‌شود و `MacOSX27.0.sdk` برای `@State` به آن نیاز دارد، اسکریپت `scripts/build-app.sh` به‌صورت خودکار از `MacOSX26.5.sdk` (در صورت نصب بودن) استفاده می‌کند تا ساخت برنامه بدون خطا انجام شود.

## ساخت و نصب

```bash
# ساخت dist/Purge.app و نصب در ~/Applications/Purge.app
./scripts/build-app.sh --install

# یا نصب برای همه کاربران در /Applications/Purge.app
./scripts/build-app.sh --install-global
```

برای ساخت بدون نصب:

```bash
./scripts/build-app.sh
```

این اسکریپت نسخه Release را کامپایل می‌کند، آیکون `AppIcon.icns` را به‌صورت برنامه‌نویسی با CoreGraphics/AppKit تولید می‌کند، فایل `Info.plist` را اعتبارسنجی کرده و برنامه را به‌صورت ad-hoc امضا می‌کند.

## اجرای تست‌ها

تمام تست‌ها روی پوشه‌های موقت و ایزوله اجرا می‌شوند و هیچ تغییری در برنامه‌های واقعی یا `~/Library` ایجاد نمی‌کنند:

```bash
# با Xcode
swift test

# فقط با Command Line Tools در macOS 27 (بدون Xcode)
env SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  swift test --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

## مجوزها و نکات

- **Full Disk Access (اختیاری)**: سیستم‌عامل macOS دسترسی به برخی مسیرها (مانند `Group Containers` و `Daemon Containers`) را محدود می‌کند. در صورت نمایش بنر *Limited Disk Access*، می‌توانید از *System Settings → Privacy & Security → Full Disk Access* دسترسی لازم را به Purge بدهید.
- **اجرای آزمایشی (Dry Run)**: در پنجره تأیید حذف می‌توانید گزینه **Dry Run** را فعال کنید تا کل فرآیند بدون حذف هیچ فایلی شبیه‌سازی شود.

## لایسنس

[MIT](LICENSE)

</div>

---

<div id="english">

# Purge

A lightweight, native macOS SwiftUI app uninstaller that deeply discovers, previews, terminates, unloads, deletes, and verifies complete removal of third-party apps and their leftovers.

## Features

- **Deep leftover discovery**: Inspects `Info.plist`, code-signing Team ID, `com.apple.security.application-groups` & `keychain-access-groups` entitlements, `~/Library` & `/Library` locations, Darwin cache/temp directories, `/usr/local/bin` & `/opt/homebrew/bin` symlinks, `LaunchAgents`/`LaunchDaemons` (including `AssociatedBundleIdentifiers`), `/Library/PrivilegedHelperTools`, `pkgutil` BOM receipts, legacy login items, and opt-in dotfiles & Keychain metadata.
- **Safety-first matching**:
  - Confidence tiers (`Exact`, `Likely`, `Low / Review`) with explicit match reasons on every row.
  - **Shared-vendor protection**: Detects sibling apps sharing the same Team ID or vendor prefix and leaves shared vendor folders unchecked by default (while still finding per-app subfolders inside them).
  - Never touches Apple system apps (`com.apple.*`, `/System/*`), Purge itself, parent `Library` directories, or symlink targets.
  - Surfaces active macOS System Extensions as read-only warnings.
- **Clean 7-step teardown**:
  1. Gracefully quit the app and nested helpers (falls back to `SIGKILL` after 3 s)
  2. Unload `LaunchAgents` and remove matching legacy login items
  3. Flush `cfprefsd` cache (`defaults delete`) so deleted preferences aren't written back
  4. Remove user-scope files (supports **Permanent Delete**, **Move to Trash**, **Dry Run**, and optional `brew uninstall --cask`)
  5. Single batched administrator prompt for root-owned `/Library` items, `LaunchDaemons`, and `pkgutil --forget` (delivered via `osascript` `on run argv` with strict path validation and shell escaping — no user-writable temp script)
  6. Optional `tccutil reset All`, `lsregister -u`, and opt-in Keychain entry removal
  7. Post-purge verification & exportable `.txt`/`.json` report
- **Orphaned Leftovers scanner**: Finds unmatched reverse-DNS leftovers in `~/Library` from previously removed apps.
- **Drag-and-drop**: Drop any `.app` onto the window or Dock icon to inspect and purge apps outside `/Applications`.
- **Zero external dependencies**: Built with pure Swift 6, SwiftUI, AppKit, and `Security.framework`.

## Requirements

- macOS 15.0 or later
- Xcode or Apple Command Line Tools with Swift 6

> **Note for macOS 27 Command Line Tools users (without Xcode):** Command Line Tools does not bundle `libSwiftUIMacros.dylib`, which `MacOSX27.0.sdk` requires for `@State`. `scripts/build-app.sh` automatically selects `MacOSX26.5.sdk` when present so builds succeed cleanly.

## Build & Install

```bash
# Build dist/Purge.app and install to ~/Applications/Purge.app
./scripts/build-app.sh --install

# Or install globally to /Applications/Purge.app
./scripts/build-app.sh --install-global
```

To build without installing:

```bash
./scripts/build-app.sh
```

The script compiles the release binary, generates `AppIcon.icns` procedurally via CoreGraphics/AppKit, validates `Info.plist`, and ad-hoc signs the bundle (`codesign --verify --deep --strict`).

## Running Tests

All tests run against isolated temporary fixture directories and never modify real apps or `~/Library`:

```bash
# With Xcode
swift test

# With macOS 27 Command Line Tools only (no Xcode)
env SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  swift test --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

## Permissions

- **Full Disk Access (optional)**: macOS protects certain containers (`Group Containers`, `Daemon Containers`). If Purge shows a *Limited Disk Access* banner, grant it access under *System Settings → Privacy & Security → Full Disk Access* to scan and clean those folders.
- **Dry Run**: Toggle **Dry Run** in the confirmation sheet to simulate any uninstall without deleting files.

## License

[MIT](LICENSE)

</div>
