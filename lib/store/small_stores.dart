import 'claims.dart';
import 'core/small_stores.dart';
import 'erase_log.dart';
import 'store_gate.dart';
import 'unreadable_rows.dart';
import 'zone_log.dart';

/// The small stores over the one store gate, seen only through their
/// contracts. Opens nothing.
({Claims claims, ZoneLog zones, EraseLog erased, UnreadableRows unreadable})
    buildSmallStores() {
  final gate = StoreGate();
  return (
    claims: ClaimStore(gate),
    zones: ZoneSpanLog(gate),
    erased: ItemEraseLog(gate),
    unreadable: UnreadableRowList(gate),
  );
}
