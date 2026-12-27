// Run from the repository root before flutter run/build on mobile.
import 'dart:io';

const ndkVersion = '28.2.13676358';
const androidAbis = {
  'arm64-v8a': 'aarch64-linux-android',
  'armeabi-v7a': 'armv7-linux-androideabi',
  'x86_64': 'x86_64-linux-android',
};

void run(String executable, List<String> args, [Map<String, String>? env]) {
  final result = Process.runSync(executable, args, environment: env);
  stdout.write(result.stdout);
  stderr.write(result.stderr);
  if (result.exitCode != 0) exit(result.exitCode);
}

void compile(String triple, [Map<String, String>? env]) {
  run('cargo', [
    'build',
    '--manifest-path',
    'native/Cargo.toml',
    '--locked',
    '--release',
    '--target',
    triple,
    '--target-dir',
    'native/target',
  ], env);
}

void android() {
  final env = Platform.environment;
  final sdk =
      env['ANDROID_HOME'] ??
      env['ANDROID_SDK_ROOT'] ??
      (Platform.isWindows
          ? '${env['LOCALAPPDATA']}/Android/Sdk'
          : Platform.isMacOS
          ? '${env['HOME']}/Library/Android/sdk'
          : '${env['HOME']}/Android/Sdk');
  final ndk = env['ANDROID_NDK_HOME'] ?? '$sdk/ndk/$ndkVersion';
  final host = Platform.isMacOS ? 'darwin' : Platform.operatingSystem;
  final clang = File(
    '$ndk/toolchains/llvm/prebuilt/$host-x86_64/bin/clang${Platform.isWindows ? '.exe' : ''}',
  );
  if (!clang.existsSync()) {
    throw StateError('请安装 Android NDK $ndkVersion，未找到 ${clang.path}');
  }
  for (final abi in androidAbis.entries) {
    final triple = abi.value;
    final prefix = 'CARGO_TARGET_${triple.replaceAll('-', '_').toUpperCase()}';
    final clangTriple = triple.replaceFirst('armv7-', 'armv7a-');
    compile(triple, {
      '${prefix}_LINKER': clang.absolute.path,
      '${prefix}_RUSTFLAGS':
          '-C link-arg=--target=${clangTriple}29 -C link-arg=-Wl,-z,max-page-size=16384',
    });
    final dest = Directory('android/app/src/main/jniLibs/${abi.key}')
      ..createSync(recursive: true);
    File('native/target/$triple/release/libzetu_core.so')
        .copySync('${dest.path}/libzetu_core.so');
  }
}

void ios() {
  if (!Platform.isMacOS) throw StateError('iOS 构建需要 macOS 与 Xcode');
  const device = 'aarch64-apple-ios';
  const simArm = 'aarch64-apple-ios-sim';
  const simIntel = 'x86_64-apple-ios';
  for (final triple in [device, simArm, simIntel]) {
    compile(triple, {'IPHONEOS_DEPLOYMENT_TARGET': '15.5'});
  }
  String library(String triple) =>
      'native/target/$triple/release/libzetu_core.a';
  Directory('ios/Rust').createSync(recursive: true);
  File(library(device)).copySync('ios/Rust/device.a');
  run('xcrun', [
    'lipo',
    '-create',
    library(simArm),
    library(simIntel),
    '-output',
    'ios/Rust/simulator.a',
  ]);
}

void main(List<String> args) {
  switch (args.singleOrNull) {
    case 'android':
      android();
    case 'ios':
      ios();
    case 'host':
      run('cargo', [
        'build',
        '--locked',
        '--manifest-path',
        'native/Cargo.toml',
        '--target-dir',
        'native/target',
      ]);
    default:
      stderr.writeln('dart run tool/build_native.dart android | ios | host');
      exitCode = 64;
  }
}
