# AGENTS.md - Highlight Moment Flutter

This document provides guidelines for AI agents working in this repository.

## Project Overview

Highlight Moment Flutter is a basketball highlight detection app using ONNX inference for iOS and Android. It detects basketball goals from video and automatically clips highlights (4 seconds before + 2 seconds after each goal).

## Build Commands

```bash
# Install dependencies
flutter pub get
cd ios && pod install && cd ..

# Run on iOS simulator (iPhone 16 Pro)
flutter run -d "iPhone 16 Pro"

# Run on Android emulator
flutter run -d emulator

# Run on iOS device
flutter run -d ios

# Run on Android device
flutter run -d android

# Clean build
flutter clean
cd ios && rm -rf Pods Podfile.lock && cd ..

# Release builds
flutter build ios --release
flutter build apk --release
flutter build appbundle --release

# Analyze code
flutter analyze

# Format code
dart format .
flutter format .
```

## Test Commands

```bash
# Run all tests
flutter test

# Run a single test file
flutter test test/widget_test.dart

# Run tests with name matching
flutter test -n "smoke test"

# Run tests with coverage
flutter test --coverage

# Run integration tests
flutter test integration_test/

# Generate launcher icons
flutter pub run flutter_launcher_icons:main
```

## Code Style Guidelines

### File Structure

- Use `library;` directive at the top of each Dart file
- Place library documentation comment before `library;`
- Group imports: Dart SDK, Flutter, third-party packages, local imports
- Use relative imports for local packages: `import 'views/home_view.dart';`

### Naming Conventions

- **Classes/Enums**: PascalCase (e.g., `GoalDetectionService`, `CalibrationState`)
- **Variables/Parameters**: camelCase (e.g., `detectionConfig`, `frameIndex`)
- **Constants**: camelCase with `k` prefix (e.g., `kCalibrationSamplesNeeded`)
- **Private members**: Leading underscore (e.g., `_rimSamples`, `_processCalibration`)
- **Constants in classes**: `static const` (e.g., `static const int calibrationSamplesNeeded = 30`)

### Types and Null Safety

- Use nullable types with `?` for optional values
- Prefer `final` over `var` for immutable variables
- Use `const` constructors where possible
- Use `required` keyword for constructor parameters
- Use `late` sparingly; prefer nullable types or initializers

### Error Handling

- Use `try/catch` for async operations with `catch (e, stackTrace)` pattern
- Log errors with `debugPrint('❌ message: $e')`
- Use `context.mounted` before calling context-dependent methods after async operations
- Throw descriptive exceptions: `throw Exception('校准失败: $reason')`

### Logging

- Use `debugPrint('[ClassName] message')` for debug logging
- Add emoji prefixes for readability: `🔄`, `✅`, `❌`, `⚠️`, `📐`
- Check `config.debugMode` before expensive debug operations

### Widgets and UI

- Use Material 3 (`useMaterial3: true` in ThemeData)
- Use `const` for widget constructors
- Follow the theme defined in `lib/theme/`: `AppColors`, `AppTypography`, `AppSizes`
- Use `AppIconButton`, `AppCard`, `AppButton` from `lib/widgets/common/`
- Handle async operations with `FutureBuilder` or stateful widgets

### State Management

- Use `Provider` for global state (see `lib/providers/settings_provider.dart`)
- Use `ChangeNotifierProvider` in `main.dart`
- Call `notifyListeners()` after state changes
- Use `copyWith()` pattern for updating config objects

### Performance

- Use `static const` for constants that don't change
- Limit list sizes with `List.unmodifiable()` for exposed collections
- Use `kIsWeb` check for web-specific code
- Avoid rebuilding entire widget trees; use `const` widgets

### Documentation

- Use `///` for documentation comments
- Document public APIs with parameters and return values
- Include Chinese comments for business logic explanations
- Add `// TODO:` comments for known issues with ticket references

## Directory Structure

```
lib/
├── main.dart              # App entry point
├── models/                # Data models (Detection, GoalEvent, etc.)
├── providers/             # State management (SettingsProvider)
├── services/              # Business logic
│   ├── goal_detection_service.dart
│   ├── video_analysis_service.dart
│   ├── native_video_extractor.dart
│   └── inference/         # ONNX inference abstraction
├── theme/                 # App theme, colors, typography
├── views/                 # Screens (HomeView, ProcessingView, etc.)
└── widgets/               # Reusable UI components
```

## Common Patterns

### Processing Video

1. Extract frames using `NativeVideoExtractor`
2. Run ONNX inference via `InferenceService`
3. Detect goals with `GoalDetectionService`
4. Clip highlights using `ffmpeg_kit_flutter_new`

### Detection Flow

```
Frame → Inference → Detection Results → GoalDetectionService.processFrame()
                                              ↓
                                    Calibration → Goal Detection
```

### Config Updates

```dart
// SettingsProvider pattern
_config = _config.copyWith(field: newValue);
notifyListeners();
await _saveSettings();
```

## Key Dependencies

- `onnxruntime`: ONNX model inference
- `video_player`: Video playback
- `ffmpeg_kit_flutter_new`: Video processing
- `camera` / `photo_manager` / `image_picker`: Media access
- `provider`: State management
- `shared_preferences`: Local storage
