import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:flutter_rust_bridge_hooks/flutter_rust_bridge_hooks.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (input.userDefines['build_assets'] == false) {
      stdout.writeln('Skipping the Rust build: user-define build_assets=false');
      return;
    }
    await FlutterRustBridgeNativeAssetsBuilder(
      cratePath: 'rust',
      extraCargoEnvironmentVariables: _bindgenEnvironment(input),
    ).run(input: input, output: output);
  });
}

// rquickjs runs bindgen on Android, which must load the NDK's libclang; Linux
// NDKs before r26 keep it under lib64, later ones and every macOS NDK under lib.
Map<String, String> _bindgenEnvironment(BuildInput input) {
  if (!input.config.buildCodeAssets ||
      input.config.code.targetOS != OS.android) {
    return const {};
  }
  final configured = Platform.environment['LIBCLANG_PATH']?.trim();
  if (configured != null && configured.isNotEmpty) {
    final env = <String, String>{'LIBCLANG_PATH': configured};
    final compiler = input.config.code.cCompiler?.compiler;
    if (compiler != null) {
      final llvmRoot = File.fromUri(compiler).parent.parent;
      final clangInclude = _findClangIncludeDir(llvmRoot);
      final target = _androidBindgenTarget(
        input.config.code.targetArchitecture,
      );
      if (clangInclude != null && target != null) {
        final sysroot = '${llvmRoot.path}${Platform.pathSeparator}sysroot';
        final extraInclude = '$sysroot/usr/include/${target.sysrootTriple}';
        final args = '--sysroot=$sysroot -I$extraInclude -isystem $clangInclude'
            .replaceAll(r'\', '/');
        env['BINDGEN_EXTRA_CLANG_ARGS_${target.envTriple}'] = args;
      }
    }
    return env;
  }
  final compiler = input.config.code.cCompiler?.compiler;
  if (compiler == null) {
    return const {};
  }
  final llvmRoot = File.fromUri(compiler).parent.parent;
  for (final name in const ['lib', 'lib64']) {
    final directory = Directory(
      '${llvmRoot.path}${Platform.pathSeparator}$name',
    );
    if (directory.existsSync() && directory.listSync().any(_isLibclang)) {
      return {'LIBCLANG_PATH': directory.path};
    }
  }
  throw StateError(
    'No libclang under ${llvmRoot.path} (lib or lib64); the NDK Flutter '
    'passed cannot run bindgen for rquickjs',
  );
}

({String envTriple, String sysrootTriple})? _androidBindgenTarget(
  Architecture arch,
) {
  return switch (arch) {
    Architecture.arm64 => (
      envTriple: 'aarch64_linux_android',
      sysrootTriple: 'aarch64-linux-android',
    ),
    Architecture.arm => (
      envTriple: 'armv7_linux_androideabi',
      sysrootTriple: 'arm-linux-androideabi',
    ),
    Architecture.x64 => (
      envTriple: 'x86_64_linux_android',
      sysrootTriple: 'x86_64-linux-android',
    ),
    _ => null,
  };
}

String? _findClangIncludeDir(Directory llvmRoot) {
  final clangDir = Directory(
    '${llvmRoot.path}${Platform.pathSeparator}lib${Platform.pathSeparator}clang',
  );
  if (!clangDir.existsSync()) {
    return null;
  }
  for (final entity in clangDir.listSync()) {
    if (entity is! Directory) {
      continue;
    }
    final includeDir = '${entity.path}${Platform.pathSeparator}include';
    if (File('$includeDir${Platform.pathSeparator}stdbool.h').existsSync()) {
      return includeDir;
    }
  }
  return null;
}

bool _isLibclang(FileSystemEntity entity) {
  return entity.path.split(Platform.pathSeparator).last.startsWith('libclang.');
}
