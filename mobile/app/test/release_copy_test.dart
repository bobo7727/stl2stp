import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stl2stp_app/app.dart';
import 'package:stl2stp_app/core/demo_engine.dart';
import 'package:stl2stp_app/core/licenses.dart';
import 'package:stl2stp_app/core/links.dart';
import 'package:stl2stp_app/core/models.dart';
import 'package:stl2stp_app/core/sample_mesh.dart';
import 'package:stl2stp_app/core/stl_reader.dart';
import 'package:stl2stp_app/l10n/strings.dart';
import 'package:stl2stp_app/screens/done_screen.dart';
import 'package:stl2stp_app/screens/flow.dart';
import 'package:stl2stp_app/screens/licenses_screen.dart';
import 'package:stl2stp_app/screens/preview_screen.dart';
import 'package:stl2stp_app/state/app_state.dart';

/// What the first release may and may not say, and the layouts that carry it.
Map<String, String> _table(String lang) => {
      for (final f in ['$lang.json', 'app_$lang.json'])
        ...(jsonDecode(File('assets/i18n/$f').readAsStringSync()) as Map).cast<String, String>()
    };

Future<AppState> _state(String lang) async {
  SharedPreferences.setMockInitialValues({'onboardingSeen': true, 'language': lang});
  final prefs = await SharedPreferences.getInstance();
  final dir = Directory.systemTemp.createTempSync('stl2stp_copy');
  addTearDown(() => dir.deleteSync(recursive: true));
  return AppState(engine: DemoEngine(stepDelay: Duration.zero), prefs: prefs, outputDir: dir);
}

LoadedModel _model() {
  final mesh = parseStlBytes(buildBracketStl());
  final b = mesh.bounds();
  return LoadedModel(
      MeshInfo(
          path: '/tmp/bracket.stl',
          fileName: 'bracket.stl',
          fileSize: 1484,
          faces: mesh.totalTriangles,
          vertices: 16,
          edges: 42,
          min: b.min,
          max: b.max,
          isAscii: false),
      mesh);
}

/// Real glyph widths: the square test font is far wider than any phone font.
Future<void> _loadRoboto() async {
  final dir = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  final loader = FontLoader('Roboto');
  for (final w in ['Regular', 'Medium', 'Bold']) {
    final bytes = File('$dir/Roboto-$w.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await S.preload();
    await _loadRoboto();
  });

  group('wording', () {
    void none(String lang, RegExp banned) {
      final hits = [for (final e in _table(lang).entries) if (banned.hasMatch(e.value)) '${e.key}: ${e.value}'];
      expect(hits, isEmpty);
    }

    test('no placeholders left', () {
      final banned = RegExp(r'\bTBD\b|\bTODO\b|待确认|待补充|待定|【', caseSensitive: false);
      none('en', banned);
      none('zh', banned);
    });

    test('no desktop comparison, no editable or never-uploaded promise', () {
      none('en', RegExp(r'desktop version|as desktop|editable|keep editing|never upload|nothing (is )?uploaded|\bphone\b', caseSensitive: false));
      none('zh', RegExp('电脑版|桌面版|可编辑|继续编辑|不会上传|，不上传|手机'));
    });

    test('WeChat and QQ: never in English, in Chinese only the save-to-Files route', () {
      none('en', RegExp(r'WeChat|\bQQ\b'));
      final zh = _table('zh').entries.where((e) => RegExp('微信|QQ').hasMatch(e.value)).toList();
      expect(zh.map((e) => e.key), ['import.help.files']);
      expect(zh.single.value, contains('存储到‘文件’'));
    });
  });

  test('Info.plist: other apps can hand over STEP files only, the .stl type for the picker stays', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    final documents = RegExp(r'<key>CFBundleDocumentTypes</key>\s*(<array>[\s\S]*?\n\t</array>)').firstMatch(plist)![1]!;
    expect(RegExp(r'<string>(com\.[^<]+)</string>').allMatches(documents).map((m) => m[1]), ['com.stl2stp.step']);
    expect(plist, matches(RegExp(r'<key>LSSupportsOpeningDocumentsInPlace</key>\s*<false/>')));
    expect(plist, contains('UTImportedTypeDeclarations'));
    expect(plist, contains('<string>stl</string>'));
  });

  testWidgets('result page shows the file name, not the sandbox path', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 1400);
    addTearDown(tester.view.reset);
    final state = await _state('en');
    final out = File('${state.outputDir.path}/bracket.step')..writeAsStringSync('x');
    final request = ConvertRequest(inputPath: '/tmp/bracket.stl', outputPath: out.path, settings: const ConvertSettings(), faces: 28);
    final result = ConvertResult(status: CoreStatus.ok, outputPath: out.path);
    await tester.pumpWidget(Stl2StpApp(
        state: state, homeOverride: DoneScreen(request: request, result: result, bytes: 1)));
    await tester.pumpAndSettle();
    expect(find.text('bracket.step'), findsOneWidget);
    expect(find.textContaining(state.outputDir.path), findsNothing);
  });

  group('preset names', () {
    for (final lang in ['en', 'zh']) {
      for (final width in [320.0, 375.0, 390.0, 430.0]) {
        for (final scale in [1.0, 1.35, 2.0, 3.1]) {
          testWidgets('$lang, ${width.toInt()} pt wide, text ×$scale: one readable line each', (tester) async {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = Size(width, 6000);
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(tester.view.reset);
            addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
            final state = await _state(lang);
            await tester.pumpWidget(Stl2StpApp(state: state, homeOverride: PreviewScreen(model: _model())));
            await tester.pumpAndSettle();
            for (final p in Preset.values) {
              final card = find.byKey(Key('preset_${p.name}'));
              final name = find.descendant(of: card, matching: find.text(_table(lang)['preset.${p.name}']!));
              final para = tester.renderObject<RenderParagraph>(find.descendant(of: name, matching: find.byType(RichText)));
              final boxes = para.getBoxesForSelection(
                  TextSelection(baseOffset: 0, extentOffset: para.text.toPlainText().length));
              expect(boxes.map((b) => b.top).toSet(), hasLength(1), reason: 'wrapped: ${p.name}');
              final r = tester.getRect(name), c = tester.getRect(card);
              expect(r.left >= c.left && r.right <= c.right, isTrue, reason: 'outside the card: $r in $c');
              expect(r.height, greaterThan(para.size.height * 0.75), reason: 'shrunk too far: ${p.name}');
            }
          });
        }
      }
    }
  });

  group('licences', () {
    test('the bundled app licence is the repository LICENSE', () {
      // Line by line: the two files are checked out with different line endings.
      expect(File(appLicenseAsset).readAsLinesSync(), File('../../LICENSE').readAsLinesSync());
      expect(File(appLicenseAsset).readAsStringSync(), contains('Apache License'));
    });

    test('the page points at the script that builds this OCCT version', () {
      for (final lang in ['en', 'zh']) {
        expect(_table(lang)['x.licenses.rebuild'], contains('mobile/app/tool/ios/build_ios_core.sh'));
      }
      final script = File('tool/ios/build_ios_core.sh').readAsStringSync();
      expect(script, contains('github.com/Open-Cascade-SAS/OCCT/archive/refs/tags/V8.0.1.tar.gz'));
      expect(occtSourceUrl, 'https://github.com/Open-Cascade-SAS/OCCT/tree/V8.0.1');
      expect(occtPackageName, contains('8.0.1'));
    });

    for (final lang in ['en', 'zh']) {
      testWidgets('licence page ($lang) names OCCT, LGPL 2.1, the exception and both sources', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 2400);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(Stl2StpApp(state: await _state(lang), homeOverride: const LicensesScreen()));
        await tester.pumpAndSettle();
        expect(find.textContaining('OCCT) 8.0.1'), findsOneWidget);
        expect(find.textContaining('LGPL 2.1'), findsOneWidget);
        expect(find.text(occtSourceUrl), findsOneWidget);
        expect(find.text(appSourceUrl), findsOneWidget);
        expect(find.text('Apache License 2.0'), findsOneWidget);
      });
    }

    test('texts missing from Flutter NOTICES are registered', () async {
      final entries = await otherLicenseEntries().toList();
      final text = {
        for (final LicenseEntry e in entries) e.packages.single: e.paragraphs.map((p) => p.text).join('\n')
      };
      expect(text[appPackageName], contains('Apache License'));
      expect(text['Material Icons font'], contains('Attribution 4.0 International'));
      final occt = text['$occtPackageName – third-party code']!;
      for (final owner in ['Regents of the University of California', 'Lucent Technologies', 'Unicode, Inc.', 'Marcin Sokalski']) {
        expect(occt, contains(owner));
      }
    });
  });
}
