// Legacy fixture adapter; inventory policy lives only in the shared checker.
import '../../tool/borders/check.dart' as shared;
export '../../tool/borders/check.dart' show importAnchor, importInventoryPath;

Set<String> flattenImportEdges(Map inventory) =>
    shared.Inventory.parse(inventory).pairs;
List<String> validateImportInventory(
  Map inventory,
  Set<String> trusted, {
  Map? previous,
}) => shared
    .compareInventory(
      shared.Inventory.parse(inventory),
      shared.Inventory(trusted, base: shared.importAnchor),
      history: [if (previous != null) shared.Inventory.parse(previous)],
    )
    .map((v) => v.text)
    .toList();
