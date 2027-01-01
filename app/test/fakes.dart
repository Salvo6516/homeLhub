// What a fake agent answers, the same for all the tests.
import 'package:homelhub/devices.dart';

Map<String, Object?> mod(String id, String name, {String? what, Map<String, Object?> more = const {}}) => {
      'id': id, 'name': name, 'description': 'Description of $name', 'category': 'System', 'state': 'on', 'installed': true,
      'custom': false, 'provides': [?what], 'page': what == null ? true : [{'type': what}], 'systems': ['Linux'], ...more,
    };

final _all = {
  'stats': mod('dashboard', 'Status', what: 'stats'),
  'files': mod('files', 'File', what: 'files'),
  'media': mod('media', 'Media', what: 'media'),
  'notifications': mod('notifications', 'Notifications', what: 'notifications'),
};

/// Answer of /info with the chosen base modules.
Map<String, Object?> infoWith(List<String> what, {List<Map<String, Object?>> more = const [], bool remote = false}) =>
    {'type': 'linux', 'api': agentApi, 'modules': [for (final w in what) _all[w]!, ...more], 'remote_install': remote};

List<DeviceModule> modules(List<String> what) => [for (final w in what) DeviceModule.fromJson(_all[w]!)];
