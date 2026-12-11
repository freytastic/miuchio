import 'package:miuchio/domain/account/sign_in_gate.dart';

class MemorySessionCheck implements SessionCheckStore {
  bool value;
  MemorySessionCheck({this.value = true});

  @override
  Future<bool> checked() async => value;
  @override
  Future<void> forget() async => value = false;
  @override
  Future<void> confirm() async => value = true;
}
