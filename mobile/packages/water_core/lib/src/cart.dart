import 'format.dart';

/// One product line being sold or delivered (same maths as the website; the server re-checks everything).
class CartLine {
  CartLine({required this.product, this.qty = 1, this.empties = 0, this.mode = 'DEPOSIT'});
  final Map<String, dynamic> product;
  int qty;
  int empties;
  String mode;                      // DEPOSIT | LOAN | SOLD for bottles going out without an empty back

  int get productId => int0(product['product_id']);
  String get kind => '${product['kind']}';
  bool get isWater => kind == 'WATER_RETURNABLE';
  int get issued => isWater ? (qty - empties).clamp(0, 9999) : 0;
  num get goods => qty * num0(product['unit_price']);
  num get deposit => isWater && mode == 'DEPOSIT' ? issued * num0(product['deposit_per_bottle']) : 0;
  num get bottle => isWater && mode == 'SOLD' ? issued * num0(product['bottle_price']) : 0;
  num get total => goods + deposit + bottle;

  Map<String, dynamic> toApi() => {
        'product_id': productId,
        'qty': qty,
        if (isWater) 'empties_returned': empties,
        if (isWater && qty > empties) 'issue_mode': mode,
      };
}

/// Home delivery charge, worked out like the server: per round and/or per bottle, free from N bottles,
/// and the rule for orders where a bottle is bought.
class DeliveryFee {
  DeliveryFee(this.rows, this.amount, this.active);
  final List<(String, num)> rows;
  final num amount;
  final bool active;

  static DeliveryFee of(Map<String, dynamic>? info, List<CartLine> lines, {bool waived = false}) {
    if (info == null || info['active'] != true) return DeliveryFee(const [], 0, false);
    bool waterKind(String k) => k == 'WATER_RETURNABLE' || k == 'WATER_NEW_BOTTLE';
    final water = lines.where((l) => waterKind(l.kind)).fold<int>(0, (a, l) => a + l.qty);
    int boughtOf(CartLine l) => l.kind == 'WATER_NEW_BOTTLE' ? l.qty : (l.kind == 'WATER_RETURNABLE' && l.mode == 'SOLD' ? l.issued : 0);
    final boughtW = lines.fold<int>(0, (a, l) => a + boughtOf(l));
    final bought = boughtW + lines.where((l) => l.kind == 'CONTAINER').fold<int>(0, (a, l) => a + l.qty);
    final freeFrom = int0(info['free_from']);
    if (freeFrom > 0 && water >= freeFrom) return DeliveryFee([('Free delivery ($freeFrom+ bottles)', 0)], 0, true);
    if (info['new_bottle'] == 'FREE_ORDER' && bought > 0) return DeliveryFee([('Free delivery (bottle bought)', 0)], 0, true);
    final count = info['new_bottle'] == 'FREE_BOTTLES' ? (water - boughtW).clamp(0, 9999) : water;
    final fixed = info['fixed']?['active'] == true ? num0(info['fixed']['price']) : 0;
    final per = info['per_bottle']?['active'] == true ? num0(info['per_bottle']['price']) : 0;
    final rows = <(String, num)>[];
    if (fixed > 0) rows.add(('Delivery charge (per round)', fixed));
    if (per > 0 && count > 0) rows.add(('Per bottle: $count × ${rs(per)}', per * count));
    if (rows.isEmpty) rows.add(('Delivery charge', 0));
    return DeliveryFee(rows, waived ? 0 : rows.fold<num>(0, (a, r) => a + r.$2), true);
  }
}
