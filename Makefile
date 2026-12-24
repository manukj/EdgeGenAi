.PHONY: pigeon

# Regenerate the type-safe platform channel code (Dart/Kotlin/Swift) from
# pigeons/messages.dart.
pigeon:
	dart run pigeon --input pigeons/messages.dart
	dart format lib/src/messages.g.dart
	perl -pi -e 's/ +$$//' android/src/main/kotlin/com/manukj/edge_gen_ai/Messages.g.kt

.PHONY: example-tools
example-tools:
	cd example && dart --packages=../edge_gen_ai_generator/.dart_tool/package_config.json ../edge_gen_ai_generator/bin/edge_gen_ai_generator.dart lib/weather_tool.dart com.example.edge_ai_example
