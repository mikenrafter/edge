import 'claims.dart';
import 'core/small_stores.dart';
import 'store_gate.dart';
import 'zone_log.dart';

/// The small stores over the one store gate, seen only through their
/// contracts. Opens nothing.
({Claims claims, ZoneLog zones}) buildSmallStores() {
  final gate = StoreGate();
  return (claims: ClaimStore(gate), zones: ZoneSpanLog(gate));
}
