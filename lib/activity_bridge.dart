import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class ActivityBridge {
  ActivityBridge._();

  static final ActivityBridge instance = ActivityBridge._();
  static const _channel = MethodChannel('com.sunset.call_activity');

  final status = ValueNotifier<Map<String, dynamic>>({});

  Future<void> refresh() async {
    try {
      status.value =
          await _channel.invokeMapMethod<String, dynamic>('getStatus') ?? {};
    } on MissingPluginException {
      status.value = {
        'lastError': 'Android tracking is only available on Android.',
      };
    } on PlatformException catch (error) {
      status.value = {'lastError': error.message ?? error.code};
    }
  }

  Future<void> ping() async {
    try {
      status.value =
          await _channel.invokeMapMethod<String, dynamic>('ping') ?? {};
    } on PlatformException catch (error) {
      final details = error.details;
      status.value = {
        if (details is Map) ...details.cast<String, dynamic>(),
        'lastError': error.message ?? error.code,
      };
    } on MissingPluginException {
      status.value = {
        'lastError': 'Android tracking is only available on Android.',
      };
    }
  }

  Future<Map<String, dynamic>> saveSim(String number) async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'saveSim',
        {'simNumber': number},
      );
      final Map<String, dynamic> value = result ?? <String, dynamic>{};
      status.value = value;
      return value;
    } on PlatformException catch (error) {
      final details = error.details;
      final Map<String, dynamic> value = {
        if (details is Map) ...details.cast<String, dynamic>(),
        'lastError': error.message ?? error.code,
      };
      status.value = value;
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> activeSims() async {
    final options =
        await _channel.invokeListMethod<dynamic>('getActiveSims') ?? [];
    return options
        .map((option) {
          if (option is! Map) {
            throw const FormatException(
              'Android returned an invalid SIM option.',
            );
          }
          return option.cast<String, dynamic>();
        })
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> selectCompanySimSlot(int subscriptionId) async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'selectCompanySim',
        {'subscriptionId': subscriptionId},
      );
      final Map<String, dynamic> value = result ?? <String, dynamic>{};
      status.value = value;
      return value;
    } on PlatformException catch (error) {
      final details = error.details;
      final Map<String, dynamic> value = {
        if (details is Map) ...details.cast<String, dynamic>(),
        'lastError': error.message ?? error.code,
      };
      status.value = value;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> syncNow() async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('syncNow');
      final Map<String, dynamic> value = result ?? <String, dynamic>{};
      if (result != null) status.value = value;
      return value;
    } on PlatformException catch (error) {
      final details = error.details;
      final Map<String, dynamic> value = {
        if (details is Map) ...details.cast<String, dynamic>(),
        'lastError': error.message ?? error.code,
      };
      status.value = value;
      rethrow;
    }
  }

  Future<bool> requestCallPermission() async =>
      await _channel.invokeMethod<bool>('requestCallPermission') ?? false;

  Future<void> requestBatteryExemption() =>
      _channel.invokeMethod<void>('requestBatteryExemption');

  Future<void> openAppSettings() =>
      _channel.invokeMethod<void>('openAppSettings');
}
