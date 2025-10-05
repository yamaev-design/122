Как использовать собранный проект (локальная сборка APK)
1) Установите Flutter SDK и Android SDK на вашу машину (следуйте https://flutter.dev/docs/get-started/install).
2) Создайте новый Flutter проект: flutter create chesnaya_cena
3) Замените pubspec.yaml и lib/main.dart на файлы из этого архива (lib/main.dart сохранён как lib_main.dart в zip — переместите/переименуйте).
4) Добавьте разрешения в android/app/src/main/AndroidManifest.xml согласно android_manifest_snippet.txt.
5) Выполните: flutter pub get
6) Соберите debug-версию: flutter run (подключённое Android устройство) или flutter build apk --release
7) APK появится в build/app/outputs/flutter-apk/app-release.apk

Замечания:
- Этот проект использует google_mlkit_text_recognition (локальный ML Kit). Убедитесь, что в android/gradle.properties и build.gradle установлены AndroidX и нужные версии Gradle.
- Код включает улучшенный парсер и диалог ручной правки полей после распознавания.
- Я не могу собрать APK внутри этого окружения, но подготовил проект, готовый для сборки у вас локально или на CI (например, GitHub Actions).
