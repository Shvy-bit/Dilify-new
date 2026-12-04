import 'package:material_ui/material_ui.dart';

class DilifyUserAccount {
  final String uid;
  final String displayName;
  final String email;
  final String? photoUrl;
  final bool isGoogleLinked;

  const DilifyUserAccount({
    required this.uid,
    required this.displayName,
    required this.email,
    this.photoUrl,
    this.isGoogleLinked = false,
  });

  String get firstName {
    final trimmed = displayName.trim();
    if (trimmed.isEmpty) return 'Usuario';
    return trimmed.split(RegExp(r'\s+')).first;
  }

  DilifyUserAccount copyWith({
    String? uid,
    String? displayName,
    String? email,
    String? photoUrl,
    bool? isGoogleLinked,
  }) {
    return DilifyUserAccount(
      uid: uid ?? this.uid,
      displayName: displayName ?? this.displayName,
      email: email ?? this.email,
      photoUrl: photoUrl ?? this.photoUrl,
      isGoogleLinked: isGoogleLinked ?? this.isGoogleLinked,
    );
  }

  Map<String, dynamic> toJson() => {
        'uid': uid,
        'displayName': displayName,
        'email': email,
        'photoUrl': photoUrl,
        'isGoogleLinked': isGoogleLinked,
      };

  factory DilifyUserAccount.fromJson(Map<String, dynamic> json) {
    return DilifyUserAccount(
      uid: (json['uid'] as String?) ?? 'local_user',
      displayName: (json['displayName'] as String?) ?? 'Usuario',
      email: (json['email'] as String?) ?? '',
      photoUrl: json['photoUrl'] as String?,
      isGoogleLinked: (json['isGoogleLinked'] as bool?) ?? false,
    );
  }
}

class DeviceButtonTarget {
  final String id;
  final String label;
  final String functionDescription;
  final Offset normalizedCenter;

  const DeviceButtonTarget({
    required this.id,
    required this.label,
    required this.functionDescription,
    required this.normalizedCenter,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'functionDescription': functionDescription,
        'dx': normalizedCenter.dx,
        'dy': normalizedCenter.dy,
      };

  factory DeviceButtonTarget.fromJson(Map<String, dynamic> json) {
    return DeviceButtonTarget(
      id: (json['id'] as String?) ?? 'btn_1',
      label: (json['label'] as String?) ?? 'INICIO',
      functionDescription:
          (json['functionDescription'] as String?) ?? 'Activar función',
      normalizedCenter: Offset(
        ((json['dx'] as num?) ?? 0.62).toDouble(),
        ((json['dy'] as num?) ?? 0.22).toDouble(),
      ),
    );
  }
}

class DeviceTaskOption {
  final String id;
  final String title;
  final String subtitle;
  final String estimatedDuration;
  final List<DeviceButtonTarget> requiredButtons;
  final List<String> stepInstructions;

  const DeviceTaskOption({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.estimatedDuration,
    required this.requiredButtons,
    required this.stepInstructions,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'estimatedDuration': estimatedDuration,
        'requiredButtons': requiredButtons.map((b) => b.toJson()).toList(),
        'stepInstructions': stepInstructions,
      };

  factory DeviceTaskOption.fromJson(Map<String, dynamic> json) {
    final rawButtons = (json['requiredButtons'] as List<dynamic>?) ?? const [];
    final rawSteps = (json['stepInstructions'] as List<dynamic>?) ?? const [];
    return DeviceTaskOption(
      id: (json['id'] as String?) ?? 'task_1',
      title: (json['title'] as String?) ?? 'Operación estándar',
      subtitle: (json['subtitle'] as String?) ?? '',
      estimatedDuration: (json['estimatedDuration'] as String?) ?? '2 min',
      requiredButtons: rawButtons
          .map((e) => DeviceButtonTarget.fromJson(e as Map<String, dynamic>))
          .toList(),
      stepInstructions: rawSteps.map((e) => e.toString()).toList(),
    );
  }
}

class RecognizedElectricalDevice {
  final String id;
  final String name;
  final String category;
  final double confidence;
  final Rect normalizedBounds;
  final List<DeviceTaskOption> suggestedTasks;

  /// Estado visible del aparato al escanearlo (encendido, puerta abierta...).
  final String currentState;

  const RecognizedElectricalDevice({
    required this.id,
    required this.name,
    required this.category,
    required this.confidence,
    required this.normalizedBounds,
    required this.suggestedTasks,
    this.currentState = '',
  });
}

class SavedOfflineGuide {
  final String id;
  final String ownerUid;
  final String deviceName;
  final String category;
  final int iconCodePoint;
  final DeviceTaskOption task;
  final DateTime savedAt;
  final int usageCount;

  const SavedOfflineGuide({
    required this.id,
    required this.ownerUid,
    required this.deviceName,
    required this.category,
    required this.iconCodePoint,
    required this.task,
    required this.savedAt,
    this.usageCount = 1,
  });

  IconData get iconData {
    switch (category) {
      case 'Cocina':
        return Icons.microwave_rounded;
      case 'Limpieza':
        return Icons.local_laundry_service_rounded;
      case 'Tecnología':
        return Icons.print_rounded;
      case 'Hogar':
        return Icons.thermostat_rounded;
      default:
        return Icons.electrical_services_rounded;
    }
  }

  SavedOfflineGuide copyWith({
    DateTime? savedAt,
    int? usageCount,
  }) {
    return SavedOfflineGuide(
      id: id,
      ownerUid: ownerUid,
      deviceName: deviceName,
      category: category,
      iconCodePoint: iconCodePoint,
      task: task,
      savedAt: savedAt ?? this.savedAt,
      usageCount: usageCount ?? this.usageCount,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'ownerUid': ownerUid,
        'deviceName': deviceName,
        'category': category,
        'iconCodePoint': iconCodePoint,
        'task': task.toJson(),
        'savedAt': savedAt.toIso8601String(),
        'usageCount': usageCount,
      };

  factory SavedOfflineGuide.fromJson(Map<String, dynamic> json) {
    return SavedOfflineGuide(
      id: (json['id'] as String?) ?? DateTime.now().toIso8601String(),
      ownerUid: (json['ownerUid'] as String?) ?? '',
      deviceName: (json['deviceName'] as String?) ?? 'Dispositivo eléctrico',
      category: (json['category'] as String?) ?? 'Hogar',
      iconCodePoint: (json['iconCodePoint'] as int?) ??
          Icons.electrical_services_rounded.codePoint,
      task: DeviceTaskOption.fromJson(json['task'] as Map<String, dynamic>),
      savedAt: DateTime.tryParse((json['savedAt'] as String?) ?? '') ??
          DateTime.now(),
      usageCount: (json['usageCount'] as int?) ?? 1,
    );
  }
}

enum FingerProximityState {
  neutral,
  nearCorrect,
  movingAway,
}