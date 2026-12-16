import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:md_staff/core/network/api_failure.dart';
import 'package:md_staff/core/providers.dart';
import 'package:md_staff/core/theme/app_theme.dart';
import 'package:md_staff/data/dto/menu_catalog.dart';
import 'package:md_staff/data/local/menu_store.dart';
import 'package:md_staff/data/repositories/menu_repository.dart';
import 'package:md_staff/features/bootstrap/session_controller.dart';
import 'package:md_staff/features/menu/menu_catalog_controller.dart';
import 'package:md_staff/features/menu/menu_controller.dart';
import 'package:md_staff/features/menu/menu_screen.dart';
import 'package:mocktail/mocktail.dart';

import 'support/fakes.dart';

void main() {
  late MockMenuRepository repository;
  late MemoryLocalCache cache;
  late DateTime now;

  setUp(() {
    repository = MockMenuRepository();
    cache = MemoryLocalCache();
    now = DateTime(2026, 1, 1, 12);
    when(() => repository.snapshot(etag: any(named: 'etag')))
        .thenAnswer((_) async => MenuSnapshot(data: menuJson(), etag: 'W/"1"'));
    when(repository.unavailableProductIds).thenAnswer((_) async => {'p2'});
  });

  List<dynamic> overrides() => [
        menuRepositoryProvider.overrideWithValue(repository),
        localCacheProvider.overrideWithValue(cache),
        clockProvider.overrideWithValue(() => now),
        sessionProvider.overrideWith(SignedInSession.new),
      ];

  ProviderContainer container() => ProviderContainer.test(overrides: overrides().cast());

  Future<MenuCatalogController> open(ProviderContainer c) async {
    c.listen(menuCatalogProvider, (_, _) {});
    await pumpEventQueue();
    return c.read(menuCatalogProvider.notifier);
  }

  Future<void> store({required Duration age, Map<String, dynamic>? data}) => MenuStore(cache).save(
        testBranch,
        StoredMenu(data: data ?? menuJson(), fetchedAt: now.subtract(age), etag: 'W/"1"'),
      );

  group('sub-categories', () {
    MenuCatalog nested() => MenuCatalog.fromJson(nestedMenuJson());
    List<String> names(MenuCatalog catalog, String? categoryId, [String search = '']) => [
          for (final p in catalog.filter(categoryId: categoryId, search: search)) p.productName,
        ];

    test('are offered under their main category, not beside it', () {
      final catalog = nested();

      expect([for (final c in catalog.categories) c.id], ['food', 'drinks']);
      expect([for (final c in catalog.subcategoriesOf('food')) c.id], ['noodles', 'rice']);
      expect(catalog.subcategoriesOf('drinks'), isEmpty);
      expect(catalog.mainCategoryOf('rice'), 'food');
    });

    test('a category lists what is under it too, in the shop’s order', () {
      final catalog = nested();

      expect(names(catalog, 'food'), ['Pad Thai', 'Set meal', 'Fried rice', 'Boat noodles']);
      expect(names(catalog, 'noodles'), ['Pad Thai', 'Boat noodles']);
      expect(names(catalog, 'rice'), ['Fried rice']);
      expect(names(catalog, 'food', 'noodle'), ['Boat noodles']);
      expect(names(catalog, 'rice', 'thai'), isEmpty);
    });

    test('a category with no chip, or gone from the menu, shows everything', () {
      final catalog = nested();

      for (final id in ['gone', 'soup']) {
        expect(catalog.selectableCategory(id), isNull);
        expect(names(catalog, id), hasLength(5));
      }
    });

    test('a switched-off parent or a loop in the data leaves no chip, and no hang', () {
      final catalog = MenuCatalog.fromJson({
        'categories': [
          {'id': 'orphan', 'category_name': 'Orphan', 'parent_category_id': 'off'},
          {'id': 'a', 'category_name': 'A', 'parent_category_id': 'b'},
          {'id': 'b', 'category_name': 'B', 'parent_category_id': 'a'},
        ],
        'products': [
          {'id': 'x', 'product_name': 'X', 'category_id': 'a'},
        ],
      });

      expect(catalog.categories, isEmpty);
      expect(catalog.mainCategoryOf('orphan'), isNull);
      expect(catalog.mainCategoryOf('a'), isNull);
      expect(names(catalog, null), ['X']);
    });

    test('survive the sold-out check', () {
      final catalog = nested().withUnavailable({'p3'});

      expect(catalog.subcategoriesOf('food'), hasLength(2));
      expect(catalog.filter(categoryId: 'rice').single.isAvailable, isFalse);
    });

    testWidgets('choosing a main category opens a second row for them', (tester) async {
      await store(age: const Duration(hours: 1), data: nestedMenuJson());
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(() {
        tester.view.reset();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: overrides().cast(),
          child: MaterialApp(theme: buildAppTheme(), home: const MenuScreen(floorItemId: 'f1')),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> choose(Finder chip) async {
        // The row scrolls; the test font is wide enough to push the last chips off the screen.
        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();
      }

      Color? fill(String label) => tester
          .widget<Material>(
            find.ancestor(of: find.text(label), matching: find.byType(Material)).first,
          )
          .color;

      expect(find.text('ทั้งหมด'), findsOneWidget);
      expect(find.text('Noodles'), findsNothing);

      await choose(find.text('Food'));
      expect(find.text('ทั้งหมด'), findsNWidgets(2));
      expect(find.text('Set meal'), findsOneWidget);
      expect(find.text('Fried rice'), findsOneWidget);
      expect(find.text('Thai tea'), findsNothing);
      final chosen = fill('Food');

      await choose(find.text('Rice'));
      expect(find.text('Fried rice'), findsOneWidget);
      expect(find.text('Set meal'), findsNothing);
      // The main category stays marked above the sub-category.
      expect(fill('Food'), chosen);
      expect(fill('Drinks'), isNot(chosen));

      // The second "All" is the whole of the main category.
      await choose(find.text('ทั้งหมด').last);
      expect(find.text('Set meal'), findsOneWidget);
      expect(find.text('Thai tea'), findsNothing);

      await choose(find.text('Drinks'));
      expect(find.text('Noodles'), findsNothing);
      expect(find.text('Thai tea'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  test('with no copy on the device, fetches and keeps one', () async {
    final c = container();
    await open(c);

    expect(c.read(menuCatalogProvider).catalog!.products, hasLength(3));
    expect((await MenuStore(cache).load(testBranch))!.etag, 'W/"1"');
    verify(() => repository.snapshot()).called(1);
  });

  test('a recent copy is used without asking the server', () async {
    await store(age: const Duration(hours: 5));
    final c = container();
    await open(c);

    expect(c.read(menuCatalogProvider).catalog!.products, hasLength(3));
    verifyNever(() => repository.snapshot(etag: any(named: 'etag')));
  });

  test('an old copy is checked with its ETag, and "unchanged" keeps it', () async {
    await store(age: const Duration(hours: 6));
    when(() => repository.snapshot(etag: 'W/"1"'))
        .thenAnswer((_) async => const MenuSnapshot(etag: 'W/"1"'));
    final c = container();
    await open(c);

    verify(() => repository.snapshot(etag: 'W/"1"')).called(1);
    expect(c.read(menuCatalogProvider).catalog!.products, hasLength(3));
    expect(c.read(menuCatalogProvider).fetchedAt, now);
    expect((await MenuStore(cache).load(testBranch))!.fetchedAt, now);
  });

  test('a failed refresh keeps the copy and records why', () async {
    await store(age: const Duration(days: 2));
    when(() => repository.snapshot(etag: any(named: 'etag')))
        .thenThrow(const ApiFailure(code: 'NETWORK_UNREACHABLE', message: 'no connection'));
    final c = container();
    await open(c);

    expect(c.read(menuCatalogProvider).catalog!.products, hasLength(3));
    expect(c.read(menuCatalogProvider).failure!.isOffline, isTrue);
  });

  test('sold-out dishes are checked at most every two minutes', () async {
    await store(age: const Duration(hours: 1));
    final c = container();
    final menu = await open(c);
    bool available(String id) =>
        c.read(menuCatalogProvider).catalog!.products.firstWhere((p) => p.id == id).isAvailable;

    await menu.refreshAvailabilityIfStale();
    expect(available('p2'), isFalse);
    expect(available('p1'), isTrue);

    now = now.add(const Duration(seconds: 119));
    await menu.refreshAvailabilityIfStale();
    verify(repository.unavailableProductIds).called(1);

    when(repository.unavailableProductIds).thenAnswer((_) async => <String>{});
    now = now.add(const Duration(seconds: 1));
    await menu.refreshAvailabilityIfStale();
    expect(available('p2'), isTrue);
  });

  test('a menu just fetched is not checked for sold-out dishes again', () async {
    final c = container();
    final menu = await open(c);

    await menu.refreshAvailabilityIfStale();

    verifyNever(repository.unavailableProductIds);
  });

  test('category, search and options come from the copy on the device', () async {
    final c = container();
    await open(c);
    c.listen(visibleProductsProvider, (_, _) {});
    c.listen(menuProvider, (_, _) {});
    List<String> shown() => [for (final p in c.read(visibleProductsProvider)) p.productName];

    expect(shown(), ['Pad Thai', 'Boat noodles', 'Thai tea']);
    c.read(menuProvider.notifier).selectCategory('c1');
    expect(shown(), ['Pad Thai', 'Boat noodles']);
    c.read(menuProvider.notifier).search('THAI');
    expect(shown(), ['Pad Thai']);
    c.read(menuProvider.notifier).selectCategory(null);
    expect(shown(), ['Pad Thai', 'Thai tea']);

    final detail = await c.read(productDetailProvider('p1').future);
    expect(detail.optionGroups.single.options.single.optionName, 'Hot');

    verify(() => repository.snapshot()).called(1);
    verifyNever(() => repository.productDetail(any()));
  });

  testWidgets('searching opens a field that can be cleared or cancelled', (tester) async {
    await store(age: const Duration(hours: 1));
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides().cast(),
        child: MaterialApp(theme: buildAppTheme(), home: const MenuScreen(floorItemId: 'f1')),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.search_rounded));
    await tester.pumpAndSettle();
    // Room above and below the field inside the bar, even at the largest text size.
    final field = tester.getRect(find.byType(TextField));
    final bar = tester.getRect(find.byType(AppBar));
    expect(field.top - bar.top, greaterThanOrEqualTo(4));
    expect(bar.bottom - field.bottom, greaterThanOrEqualTo(4));
    expect(find.byIcon(Icons.cancel_rounded), findsNothing);

    await tester.enterText(find.byType(TextField), 'tea');
    await tester.pumpAndSettle();
    // The clear button appearing must not make the field grow.
    expect(tester.getRect(find.byType(TextField)).height, field.height);
    expect(find.text('Pad Thai'), findsNothing);
    expect(find.text('Thai tea'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.cancel_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Pad Thai'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'tea');
    await tester.tap(find.text('ยกเลิก'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Pad Thai'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the menu screen polls nothing, however long it stays open', (tester) async {
    await store(age: const Duration(hours: 1));
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides().cast(),
        child: MaterialApp(theme: buildAppTheme(), home: const MenuScreen(floorItemId: 'f1')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pad Thai'), findsOneWidget);

    now = now.add(const Duration(minutes: 30));
    await tester.pump(const Duration(minutes: 30));

    // The one check on the way in; none since, and no timer left behind.
    verify(repository.unavailableProductIds).called(1);
    verifyNever(() => repository.snapshot(etag: any(named: 'etag')));
  });
}
