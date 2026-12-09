import 'package:admin/device/device_controls.dart';

class FakeDeviceControls implements DeviceControls {
  final List<String> calls = [];

  @override
  Future<void> setKeepScreenOn(bool on) async => calls.add('keepScreenOn:$on');

  @override
  Future<bool> openNotificationSettings() async {
    calls.add('openNotificationSettings');
    return true;
  }
}
