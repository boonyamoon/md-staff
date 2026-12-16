import 'json.dart';
import 'menu_dto.dart';

/// The whole menu, held in memory and searched there: choosing a category or typing a search never
/// goes to the server.
class MenuCatalog {
  MenuCatalog._(this._allCategories, this.products, this._details)
      : categories = [
          for (final category in _allCategories)
            if (category.parentCategoryId == null) category,
        ],
        _categoriesById = {for (final category in _allCategories) category.id: category},
        _byCategory = _group(_allCategories, products),
        _searchKeys = [for (final product in products) product.productName.toLowerCase()];

  /// From the `{categories, products}` document `MenuRepository.snapshot` returns.
  factory MenuCatalog.fromJson(Map<String, dynamic> json) => MenuCatalog._(
        asList(json['categories'], MenuCategory.fromJson),
        asList(json['products'], MenuProduct.fromJson),
        {
          for (final product in asList(json['products'], (m) => m))
            if (product.containsKey('option_groups'))
              asString(product['id']): ProductDetail.fromJson(product),
        },
      );

  /// The main categories, in the order the shop set. Those under them: [subcategoriesOf].
  final List<MenuCategory> categories;

  /// In the order the shop set, as the server sends them.
  final List<MenuProduct> products;

  final List<MenuCategory> _allCategories;
  final Map<String, MenuCategory> _categoriesById;
  final Map<String, ProductDetail> _details;
  final Map<String, List<int>> _byCategory;
  final List<String> _searchKeys;

  /// A category lists the products of those under it as well as its own, in the menu's order.
  static Map<String, List<int>> _group(
    List<MenuCategory> categories,
    List<MenuProduct> products,
  ) {
    final parents = {for (final category in categories) category.id: category.parentCategoryId};
    final grouped = <String, List<int>>{};
    for (var i = 0; i < products.length; i++) {
      // [seen] ends the climb should categories ever point round in a circle.
      final seen = <String>{};
      for (var id = products[i].categoryId; id != null && seen.add(id); id = parents[id]) {
        grouped.putIfAbsent(id, () => <int>[]).add(i);
      }
    }
    return grouped;
  }

  /// The categories directly under [categoryId], in the order the shop set.
  List<MenuCategory> subcategoriesOf(String categoryId) => [
        for (final category in _allCategories)
          if (category.parentCategoryId == categoryId) category,
      ];

  /// The main category [categoryId] is chosen under: itself, or the one above it. Null when no
  /// chip stands for it — all products, or a category gone from the menu since it was chosen.
  String? mainCategoryOf(String? categoryId) {
    final category = _categoriesById[categoryId];
    if (category == null) return null;
    if (category.parentCategoryId == null) return category.id;
    final parent = _categoriesById[category.parentCategoryId];
    return parent != null && parent.parentCategoryId == null ? parent.id : null;
  }

  /// [categoryId] while there is a chip for it, otherwise null: all products.
  String? selectableCategory(String? categoryId) =>
      mainCategoryOf(categoryId) == null ? null : categoryId;

  /// A product's options, when the menu came with them (see `MenuRepository.snapshot`).
  ProductDetail? detail(String productId) => _details[productId];

  /// The products of [categoryId] and everything under it (all products when null, or when it has
  /// no chip) whose name contains [search].
  List<MenuProduct> filter({String? categoryId, String search = ''}) {
    final term = search.trim().toLowerCase();
    final selected = selectableCategory(categoryId);
    if (selected == null && term.isEmpty) return products;
    final candidates = selected == null
        ? Iterable<int>.generate(products.length)
        : (_byCategory[selected] ?? const <int>[]);
    return [
      for (final i in candidates)
        if (term.isEmpty || _searchKeys[i].contains(term)) products[i],
    ];
  }

  /// The same menu with exactly [unavailable] marked sold out.
  MenuCatalog withUnavailable(Set<String> unavailable) => MenuCatalog._(
        _allCategories,
        [
          for (final product in products)
            product.isAvailable == !unavailable.contains(product.id)
                ? product
                : product.copyWith(isAvailable: !unavailable.contains(product.id)),
        ],
        _details,
      );
}
