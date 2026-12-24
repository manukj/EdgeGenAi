# edge_gen_ai_generator

Generate a shared Dart tool registry and app-private Kotlin AppFunctions for
[edge_gen_ai](https://pub.dev/packages/edge_gen_ai) 1.x. This is a development
tool. Generated code imports the runtime package.

Add `edge_gen_ai` as a dependency and `edge_gen_ai_generator` as a dev dependency
in the Flutter app. Put the functions in one library such as `lib/tools.dart`.

```dart
import 'package:edge_gen_ai/edge_gen_ai.dart';

@EdgeFunction(description: 'Look up simulated weather for a city.')
Future<String> weather(String city) async => 'Sunny in $city';
```

Run from the app root, replacing the Android package with your namespace.

```sh
dart run edge_gen_ai_generator lib/tools.dart com.example.app
```

Import `tools.edge.dart` and pass `edgeTools` to `EdgeAgent(tools: edgeTools)`.
The CLI writes the registry next to its input and a single `EdgeTools.kt` in
the app's main Kotlin source tree. Re-run after changing the annotations.
Use one input file per app. Public top-level functions may return `String`
or `Future<String>` and accept required positional `String`, `int`, `double`
and `bool` arguments. Use a literal description and unique function names.

For native Android Agent tools, enable KSP and add the Jetpack AppFunctions
runtime and compiler. Register `EdgeAppFunctionService` in the manifest and
reference `edge_app_functions.xml`. See the
[example Android host](https://github.com/manukj/EdgeAi/tree/master/example/android/app)
for the manifest and Gradle settings. The service accepts calls only during
an active tool-enabled turn. Keep generated functions safe for automatic use.
On Apple and managed Android, the Dart registry works without the Android service.
