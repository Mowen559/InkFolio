import 'dart:convert';

/// 规则订阅源 / 资源仓库领域实体 (RuleSource)
/// 严格遵循纯白盒与去中心化原则，由用户完全自主添加和管理，本地数据库持久化。
class RuleSource {
  final String id;
  final String name;
  final String url;
  final String? description;
  final bool isActive;
  final int createdAt;

  const RuleSource({
    required this.id,
    required this.name,
    required this.url,
    this.description,
    this.isActive = false,
    required this.createdAt,
  });

  RuleSource copyWith({
    String? id,
    String? name,
    String? url,
    String? description,
    bool? isActive,
    int? createdAt,
  }) {
    return RuleSource(
      id: id ?? this.id,
      name: name ?? this.name,
      url: url ?? this.url,
      description: description ?? this.description,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'url': url,
      'description': description,
      'is_active': isActive ? 1 : 0,
      'created_at': createdAt,
    };
  }

  factory RuleSource.fromMap(Map<String, dynamic> map) {
    return RuleSource(
      id: map['id']?.toString() ?? '',
      name: map['name']?.toString() ?? '未命名规则源',
      url: map['url']?.toString() ?? '',
      description: map['description']?.toString(),
      isActive: map['is_active'] == 1 || map['is_active'] == true,
      createdAt: map['created_at'] is int
          ? map['created_at'] as int
          : int.tryParse(map['created_at']?.toString() ?? '') ?? 0,
    );
  }

  String toJson() => json.encode(toMap());

  factory RuleSource.fromJson(String source) =>
      RuleSource.fromMap(json.decode(source) as Map<String, dynamic>);
}
