# Офлайн-сейф для документов (Offline Document Vault)

Нативное iOS-приложение (iOS 17+, Swift 5.9+, SwiftUI, SwiftData) для локального хранения документов без облака и регистрации.

## Возможности
- **Security Gate:** блокировка при запуске и возврате из фона (`Face ID` / `Touch ID` / код-пароль устройства) + отдельное окно размытия для App Switcher.
- **Шифрование на диске:** изображения и база SwiftData лежат в `Application Support/Vault` с `FileProtectionType.complete` и отключённым бэкапом/CloudKit.
- **Офлайн-OCR + QR:** фоновое распознавание русского и английского текста (`VNRecognizeTextRequest`) и QR-кодов (`CIDetector`), умный поиск (включая слитные серии/номера).
- **Сканер и импорт:** `VNDocumentCameraViewController`, `PhotosPicker` и импорт PDF/изображений из Файлов; многостраничные карточки.
- **Просмотр и экспорт:** постраничный зум (`UIScrollView`), копирование распознанных номеров в одно касание (локальный буфер с TTL 2 мин), сборка выбранных страниц в PDF с опциональным паролем.

## Локальная сборка на macOS
```bash
brew install xcodegen
xcodegen generate
open OfflineVault.xcodeproj
```

## Сборка `.ipa` в GitHub Actions
При каждом пуше workflow [`.github/workflows/build-ipa.yml`](.github/workflows/build-ipa.yml) собирает `OfflineVault-unsigned.ipa` на раннере `macos-15` и прикрепляет его в **Artifacts** запуска (готов для подписи через AltStore / SideStore / Sideloadly / `ios-app-signer`).
