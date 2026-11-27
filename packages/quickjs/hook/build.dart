import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    final windows = input.config.code.targetOS == OS.windows;
    await CBuilder.library(
      name: 'quickjs',
      // Must match the @DefaultAsset in lib/src/bindings.dart.
      assetName: 'src/bindings.dart',
      sources: [
        'third_party/quickjs-ng/quickjs-amalgam.c',
        'src/quickjs_shim.c',
      ],
      includes: ['third_party/quickjs-ng'],
      std: 'c11',
      defines: {
        'QUICKJS_NG_BUILD': null,
        '_GNU_SOURCE': null,
        if (windows) ...{'WIN32_LEAN_AND_MEAN': null, '_WIN32_WINNT': '0x0601'},
      },
      flags: [
        if (windows) '/experimental:c11atomics' else '-funsigned-char',
        if (!windows) '-fvisibility=hidden',
      ],
      libraries: [if (!windows) 'm'],
    ).run(input: input, output: output);
  });
}
