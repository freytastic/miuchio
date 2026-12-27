import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/data/api/user_api.dart';
import 'package:miuchio/ui/settings/storage_tally.dart';

class _Api extends UserService {
  int asked = 0;
  AccountUse? answer = (used: 10, quota: 100);

  @override
  Future<AccountUse?> getStorage() async {
    asked++;
    return answer;
  }
}

void main() {
  final tally = StorageTally.instance;

  test('used space is asked again only when your uploads changed', () async {
    final api = _Api();
    await tally.account('once', 5, api);
    await tally.account('once', 5, api);
    expect(api.asked, 1);

    await tally.account('once', 6, api);
    expect(api.asked, 2);
  });

  test('a failed fetch keeps the last known space', () async {
    final api = _Api();
    await tally.account('offline', 5, api);
    api.answer = null;
    expect((await tally.account('offline', 6, api))?.used, 10);
    expect(tally.cachedAccount('offline')?.used, 10);
    expect(tally.cachedAccount('someone else'), isNull);
  });
}
