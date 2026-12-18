// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'host_database.dart';

// ignore_for_file: type=lint
class $HostDocumentsTable extends HostDocuments
    with TableInfo<$HostDocumentsTable, HostDocument> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HostDocumentsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _scopeMeta = const VerificationMeta('scope');
  @override
  late final GeneratedColumn<String> scope = GeneratedColumn<String>(
    'scope',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  @override
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [scope, payload];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'host_documents';
  @override
  VerificationContext validateIntegrity(
    Insertable<HostDocument> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('scope')) {
      context.handle(
        _scopeMeta,
        scope.isAcceptableOrUnknown(data['scope']!, _scopeMeta),
      );
    } else if (isInserting) {
      context.missing(_scopeMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {scope};
  @override
  HostDocument map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HostDocument(
      scope: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}scope'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      )!,
    );
  }

  @override
  $HostDocumentsTable createAlias(String alias) {
    return $HostDocumentsTable(attachedDatabase, alias);
  }
}

class HostDocument extends DataClass implements Insertable<HostDocument> {
  final String scope;
  final String payload;
  const HostDocument({required this.scope, required this.payload});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['scope'] = Variable<String>(scope);
    map['payload'] = Variable<String>(payload);
    return map;
  }

  HostDocumentsCompanion toCompanion(bool nullToAbsent) {
    return HostDocumentsCompanion(scope: Value(scope), payload: Value(payload));
  }

  factory HostDocument.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HostDocument(
      scope: serializer.fromJson<String>(json['scope']),
      payload: serializer.fromJson<String>(json['payload']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'scope': serializer.toJson<String>(scope),
      'payload': serializer.toJson<String>(payload),
    };
  }

  HostDocument copyWith({String? scope, String? payload}) => HostDocument(
    scope: scope ?? this.scope,
    payload: payload ?? this.payload,
  );
  HostDocument copyWithCompanion(HostDocumentsCompanion data) {
    return HostDocument(
      scope: data.scope.present ? data.scope.value : this.scope,
      payload: data.payload.present ? data.payload.value : this.payload,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HostDocument(')
          ..write('scope: $scope, ')
          ..write('payload: $payload')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(scope, payload);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HostDocument &&
          other.scope == this.scope &&
          other.payload == this.payload);
}

class HostDocumentsCompanion extends UpdateCompanion<HostDocument> {
  final Value<String> scope;
  final Value<String> payload;
  final Value<int> rowid;
  const HostDocumentsCompanion({
    this.scope = const Value.absent(),
    this.payload = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  HostDocumentsCompanion.insert({
    required String scope,
    required String payload,
    this.rowid = const Value.absent(),
  }) : scope = Value(scope),
       payload = Value(payload);
  static Insertable<HostDocument> custom({
    Expression<String>? scope,
    Expression<String>? payload,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (scope != null) 'scope': scope,
      if (payload != null) 'payload': payload,
      if (rowid != null) 'rowid': rowid,
    });
  }

  HostDocumentsCompanion copyWith({
    Value<String>? scope,
    Value<String>? payload,
    Value<int>? rowid,
  }) {
    return HostDocumentsCompanion(
      scope: scope ?? this.scope,
      payload: payload ?? this.payload,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (scope.present) {
      map['scope'] = Variable<String>(scope.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HostDocumentsCompanion(')
          ..write('scope: $scope, ')
          ..write('payload: $payload, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $HostCreatorsTable extends HostCreators
    with TableInfo<$HostCreatorsTable, HostCreator> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HostCreatorsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  @override
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, payload];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'host_creators';
  @override
  VerificationContext validateIntegrity(
    Insertable<HostCreator> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  HostCreator map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HostCreator(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      )!,
    );
  }

  @override
  $HostCreatorsTable createAlias(String alias) {
    return $HostCreatorsTable(attachedDatabase, alias);
  }
}

class HostCreator extends DataClass implements Insertable<HostCreator> {
  final String id;
  final String payload;
  const HostCreator({required this.id, required this.payload});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['payload'] = Variable<String>(payload);
    return map;
  }

  HostCreatorsCompanion toCompanion(bool nullToAbsent) {
    return HostCreatorsCompanion(id: Value(id), payload: Value(payload));
  }

  factory HostCreator.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HostCreator(
      id: serializer.fromJson<String>(json['id']),
      payload: serializer.fromJson<String>(json['payload']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'payload': serializer.toJson<String>(payload),
    };
  }

  HostCreator copyWith({String? id, String? payload}) =>
      HostCreator(id: id ?? this.id, payload: payload ?? this.payload);
  HostCreator copyWithCompanion(HostCreatorsCompanion data) {
    return HostCreator(
      id: data.id.present ? data.id.value : this.id,
      payload: data.payload.present ? data.payload.value : this.payload,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HostCreator(')
          ..write('id: $id, ')
          ..write('payload: $payload')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, payload);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HostCreator &&
          other.id == this.id &&
          other.payload == this.payload);
}

class HostCreatorsCompanion extends UpdateCompanion<HostCreator> {
  final Value<String> id;
  final Value<String> payload;
  final Value<int> rowid;
  const HostCreatorsCompanion({
    this.id = const Value.absent(),
    this.payload = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  HostCreatorsCompanion.insert({
    required String id,
    required String payload,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       payload = Value(payload);
  static Insertable<HostCreator> custom({
    Expression<String>? id,
    Expression<String>? payload,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (payload != null) 'payload': payload,
      if (rowid != null) 'rowid': rowid,
    });
  }

  HostCreatorsCompanion copyWith({
    Value<String>? id,
    Value<String>? payload,
    Value<int>? rowid,
  }) {
    return HostCreatorsCompanion(
      id: id ?? this.id,
      payload: payload ?? this.payload,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HostCreatorsCompanion(')
          ..write('id: $id, ')
          ..write('payload: $payload, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $HostAccountsTable extends HostAccounts
    with TableInfo<$HostAccountsTable, HostAccount> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HostAccountsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _identityMeta = const VerificationMeta(
    'identity',
  );
  @override
  late final GeneratedColumn<String> identity = GeneratedColumn<String>(
    'identity',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _instanceIdMeta = const VerificationMeta(
    'instanceId',
  );
  @override
  late final GeneratedColumn<String> instanceId = GeneratedColumn<String>(
    'instance_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  @override
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, identity, instanceId, payload];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'host_accounts';
  @override
  VerificationContext validateIntegrity(
    Insertable<HostAccount> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('identity')) {
      context.handle(
        _identityMeta,
        identity.isAcceptableOrUnknown(data['identity']!, _identityMeta),
      );
    } else if (isInserting) {
      context.missing(_identityMeta);
    }
    if (data.containsKey('instance_id')) {
      context.handle(
        _instanceIdMeta,
        instanceId.isAcceptableOrUnknown(data['instance_id']!, _instanceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_instanceIdMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  HostAccount map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HostAccount(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      identity: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}identity'],
      )!,
      instanceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}instance_id'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      )!,
    );
  }

  @override
  $HostAccountsTable createAlias(String alias) {
    return $HostAccountsTable(attachedDatabase, alias);
  }
}

class HostAccount extends DataClass implements Insertable<HostAccount> {
  final String id;
  final String identity;
  final String instanceId;
  final String payload;
  const HostAccount({
    required this.id,
    required this.identity,
    required this.instanceId,
    required this.payload,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['identity'] = Variable<String>(identity);
    map['instance_id'] = Variable<String>(instanceId);
    map['payload'] = Variable<String>(payload);
    return map;
  }

  HostAccountsCompanion toCompanion(bool nullToAbsent) {
    return HostAccountsCompanion(
      id: Value(id),
      identity: Value(identity),
      instanceId: Value(instanceId),
      payload: Value(payload),
    );
  }

  factory HostAccount.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HostAccount(
      id: serializer.fromJson<String>(json['id']),
      identity: serializer.fromJson<String>(json['identity']),
      instanceId: serializer.fromJson<String>(json['instanceId']),
      payload: serializer.fromJson<String>(json['payload']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'identity': serializer.toJson<String>(identity),
      'instanceId': serializer.toJson<String>(instanceId),
      'payload': serializer.toJson<String>(payload),
    };
  }

  HostAccount copyWith({
    String? id,
    String? identity,
    String? instanceId,
    String? payload,
  }) => HostAccount(
    id: id ?? this.id,
    identity: identity ?? this.identity,
    instanceId: instanceId ?? this.instanceId,
    payload: payload ?? this.payload,
  );
  HostAccount copyWithCompanion(HostAccountsCompanion data) {
    return HostAccount(
      id: data.id.present ? data.id.value : this.id,
      identity: data.identity.present ? data.identity.value : this.identity,
      instanceId: data.instanceId.present
          ? data.instanceId.value
          : this.instanceId,
      payload: data.payload.present ? data.payload.value : this.payload,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HostAccount(')
          ..write('id: $id, ')
          ..write('identity: $identity, ')
          ..write('instanceId: $instanceId, ')
          ..write('payload: $payload')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, identity, instanceId, payload);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HostAccount &&
          other.id == this.id &&
          other.identity == this.identity &&
          other.instanceId == this.instanceId &&
          other.payload == this.payload);
}

class HostAccountsCompanion extends UpdateCompanion<HostAccount> {
  final Value<String> id;
  final Value<String> identity;
  final Value<String> instanceId;
  final Value<String> payload;
  final Value<int> rowid;
  const HostAccountsCompanion({
    this.id = const Value.absent(),
    this.identity = const Value.absent(),
    this.instanceId = const Value.absent(),
    this.payload = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  HostAccountsCompanion.insert({
    required String id,
    required String identity,
    required String instanceId,
    required String payload,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       identity = Value(identity),
       instanceId = Value(instanceId),
       payload = Value(payload);
  static Insertable<HostAccount> custom({
    Expression<String>? id,
    Expression<String>? identity,
    Expression<String>? instanceId,
    Expression<String>? payload,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (identity != null) 'identity': identity,
      if (instanceId != null) 'instance_id': instanceId,
      if (payload != null) 'payload': payload,
      if (rowid != null) 'rowid': rowid,
    });
  }

  HostAccountsCompanion copyWith({
    Value<String>? id,
    Value<String>? identity,
    Value<String>? instanceId,
    Value<String>? payload,
    Value<int>? rowid,
  }) {
    return HostAccountsCompanion(
      id: id ?? this.id,
      identity: identity ?? this.identity,
      instanceId: instanceId ?? this.instanceId,
      payload: payload ?? this.payload,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (identity.present) {
      map['identity'] = Variable<String>(identity.value);
    }
    if (instanceId.present) {
      map['instance_id'] = Variable<String>(instanceId.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HostAccountsCompanion(')
          ..write('id: $id, ')
          ..write('identity: $identity, ')
          ..write('instanceId: $instanceId, ')
          ..write('payload: $payload, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $HostCreatorAccountsTable extends HostCreatorAccounts
    with TableInfo<$HostCreatorAccountsTable, HostCreatorAccount> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HostCreatorAccountsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _creatorIdMeta = const VerificationMeta(
    'creatorId',
  );
  @override
  late final GeneratedColumn<String> creatorId = GeneratedColumn<String>(
    'creator_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES host_creators (id)',
    ),
  );
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES host_accounts (id)',
    ),
  );
  @override
  List<GeneratedColumn> get $columns => [creatorId, accountId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'host_creator_accounts';
  @override
  VerificationContext validateIntegrity(
    Insertable<HostCreatorAccount> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('creator_id')) {
      context.handle(
        _creatorIdMeta,
        creatorId.isAcceptableOrUnknown(data['creator_id']!, _creatorIdMeta),
      );
    } else if (isInserting) {
      context.missing(_creatorIdMeta);
    }
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {creatorId, accountId};
  @override
  HostCreatorAccount map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HostCreatorAccount(
      creatorId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}creator_id'],
      )!,
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
    );
  }

  @override
  $HostCreatorAccountsTable createAlias(String alias) {
    return $HostCreatorAccountsTable(attachedDatabase, alias);
  }
}

class HostCreatorAccount extends DataClass
    implements Insertable<HostCreatorAccount> {
  final String creatorId;
  final String accountId;
  const HostCreatorAccount({required this.creatorId, required this.accountId});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['creator_id'] = Variable<String>(creatorId);
    map['account_id'] = Variable<String>(accountId);
    return map;
  }

  HostCreatorAccountsCompanion toCompanion(bool nullToAbsent) {
    return HostCreatorAccountsCompanion(
      creatorId: Value(creatorId),
      accountId: Value(accountId),
    );
  }

  factory HostCreatorAccount.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HostCreatorAccount(
      creatorId: serializer.fromJson<String>(json['creatorId']),
      accountId: serializer.fromJson<String>(json['accountId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'creatorId': serializer.toJson<String>(creatorId),
      'accountId': serializer.toJson<String>(accountId),
    };
  }

  HostCreatorAccount copyWith({String? creatorId, String? accountId}) =>
      HostCreatorAccount(
        creatorId: creatorId ?? this.creatorId,
        accountId: accountId ?? this.accountId,
      );
  HostCreatorAccount copyWithCompanion(HostCreatorAccountsCompanion data) {
    return HostCreatorAccount(
      creatorId: data.creatorId.present ? data.creatorId.value : this.creatorId,
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HostCreatorAccount(')
          ..write('creatorId: $creatorId, ')
          ..write('accountId: $accountId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(creatorId, accountId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HostCreatorAccount &&
          other.creatorId == this.creatorId &&
          other.accountId == this.accountId);
}

class HostCreatorAccountsCompanion extends UpdateCompanion<HostCreatorAccount> {
  final Value<String> creatorId;
  final Value<String> accountId;
  final Value<int> rowid;
  const HostCreatorAccountsCompanion({
    this.creatorId = const Value.absent(),
    this.accountId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  HostCreatorAccountsCompanion.insert({
    required String creatorId,
    required String accountId,
    this.rowid = const Value.absent(),
  }) : creatorId = Value(creatorId),
       accountId = Value(accountId);
  static Insertable<HostCreatorAccount> custom({
    Expression<String>? creatorId,
    Expression<String>? accountId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (creatorId != null) 'creator_id': creatorId,
      if (accountId != null) 'account_id': accountId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  HostCreatorAccountsCompanion copyWith({
    Value<String>? creatorId,
    Value<String>? accountId,
    Value<int>? rowid,
  }) {
    return HostCreatorAccountsCompanion(
      creatorId: creatorId ?? this.creatorId,
      accountId: accountId ?? this.accountId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (creatorId.present) {
      map['creator_id'] = Variable<String>(creatorId.value);
    }
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HostCreatorAccountsCompanion(')
          ..write('creatorId: $creatorId, ')
          ..write('accountId: $accountId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $HostWorksTable extends HostWorks
    with TableInfo<$HostWorksTable, HostWork> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HostWorksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _refMeta = const VerificationMeta('ref');
  @override
  late final GeneratedColumn<String> ref = GeneratedColumn<String>(
    'ref',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _instanceIdMeta = const VerificationMeta(
    'instanceId',
  );
  @override
  late final GeneratedColumn<String> instanceId = GeneratedColumn<String>(
    'instance_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _workIdMeta = const VerificationMeta('workId');
  @override
  late final GeneratedColumn<String> workId = GeneratedColumn<String>(
    'work_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _starredMeta = const VerificationMeta(
    'starred',
  );
  @override
  late final GeneratedColumn<bool> starred = GeneratedColumn<bool>(
    'starred',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("starred" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _savedAtMeta = const VerificationMeta(
    'savedAt',
  );
  @override
  late final GeneratedColumn<String> savedAt = GeneratedColumn<String>(
    'saved_at',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  @override
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    ref,
    instanceId,
    workId,
    starred,
    savedAt,
    payload,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'host_works';
  @override
  VerificationContext validateIntegrity(
    Insertable<HostWork> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('ref')) {
      context.handle(
        _refMeta,
        ref.isAcceptableOrUnknown(data['ref']!, _refMeta),
      );
    } else if (isInserting) {
      context.missing(_refMeta);
    }
    if (data.containsKey('instance_id')) {
      context.handle(
        _instanceIdMeta,
        instanceId.isAcceptableOrUnknown(data['instance_id']!, _instanceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_instanceIdMeta);
    }
    if (data.containsKey('work_id')) {
      context.handle(
        _workIdMeta,
        workId.isAcceptableOrUnknown(data['work_id']!, _workIdMeta),
      );
    } else if (isInserting) {
      context.missing(_workIdMeta);
    }
    if (data.containsKey('starred')) {
      context.handle(
        _starredMeta,
        starred.isAcceptableOrUnknown(data['starred']!, _starredMeta),
      );
    }
    if (data.containsKey('saved_at')) {
      context.handle(
        _savedAtMeta,
        savedAt.isAcceptableOrUnknown(data['saved_at']!, _savedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_savedAtMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {ref};
  @override
  HostWork map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HostWork(
      ref: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ref'],
      )!,
      instanceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}instance_id'],
      )!,
      workId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}work_id'],
      )!,
      starred: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}starred'],
      )!,
      savedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}saved_at'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      )!,
    );
  }

  @override
  $HostWorksTable createAlias(String alias) {
    return $HostWorksTable(attachedDatabase, alias);
  }
}

class HostWork extends DataClass implements Insertable<HostWork> {
  final String ref;
  final String instanceId;
  final String workId;
  final bool starred;
  final String savedAt;
  final String payload;
  const HostWork({
    required this.ref,
    required this.instanceId,
    required this.workId,
    required this.starred,
    required this.savedAt,
    required this.payload,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['ref'] = Variable<String>(ref);
    map['instance_id'] = Variable<String>(instanceId);
    map['work_id'] = Variable<String>(workId);
    map['starred'] = Variable<bool>(starred);
    map['saved_at'] = Variable<String>(savedAt);
    map['payload'] = Variable<String>(payload);
    return map;
  }

  HostWorksCompanion toCompanion(bool nullToAbsent) {
    return HostWorksCompanion(
      ref: Value(ref),
      instanceId: Value(instanceId),
      workId: Value(workId),
      starred: Value(starred),
      savedAt: Value(savedAt),
      payload: Value(payload),
    );
  }

  factory HostWork.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HostWork(
      ref: serializer.fromJson<String>(json['ref']),
      instanceId: serializer.fromJson<String>(json['instanceId']),
      workId: serializer.fromJson<String>(json['workId']),
      starred: serializer.fromJson<bool>(json['starred']),
      savedAt: serializer.fromJson<String>(json['savedAt']),
      payload: serializer.fromJson<String>(json['payload']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'ref': serializer.toJson<String>(ref),
      'instanceId': serializer.toJson<String>(instanceId),
      'workId': serializer.toJson<String>(workId),
      'starred': serializer.toJson<bool>(starred),
      'savedAt': serializer.toJson<String>(savedAt),
      'payload': serializer.toJson<String>(payload),
    };
  }

  HostWork copyWith({
    String? ref,
    String? instanceId,
    String? workId,
    bool? starred,
    String? savedAt,
    String? payload,
  }) => HostWork(
    ref: ref ?? this.ref,
    instanceId: instanceId ?? this.instanceId,
    workId: workId ?? this.workId,
    starred: starred ?? this.starred,
    savedAt: savedAt ?? this.savedAt,
    payload: payload ?? this.payload,
  );
  HostWork copyWithCompanion(HostWorksCompanion data) {
    return HostWork(
      ref: data.ref.present ? data.ref.value : this.ref,
      instanceId: data.instanceId.present
          ? data.instanceId.value
          : this.instanceId,
      workId: data.workId.present ? data.workId.value : this.workId,
      starred: data.starred.present ? data.starred.value : this.starred,
      savedAt: data.savedAt.present ? data.savedAt.value : this.savedAt,
      payload: data.payload.present ? data.payload.value : this.payload,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HostWork(')
          ..write('ref: $ref, ')
          ..write('instanceId: $instanceId, ')
          ..write('workId: $workId, ')
          ..write('starred: $starred, ')
          ..write('savedAt: $savedAt, ')
          ..write('payload: $payload')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(ref, instanceId, workId, starred, savedAt, payload);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HostWork &&
          other.ref == this.ref &&
          other.instanceId == this.instanceId &&
          other.workId == this.workId &&
          other.starred == this.starred &&
          other.savedAt == this.savedAt &&
          other.payload == this.payload);
}

class HostWorksCompanion extends UpdateCompanion<HostWork> {
  final Value<String> ref;
  final Value<String> instanceId;
  final Value<String> workId;
  final Value<bool> starred;
  final Value<String> savedAt;
  final Value<String> payload;
  final Value<int> rowid;
  const HostWorksCompanion({
    this.ref = const Value.absent(),
    this.instanceId = const Value.absent(),
    this.workId = const Value.absent(),
    this.starred = const Value.absent(),
    this.savedAt = const Value.absent(),
    this.payload = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  HostWorksCompanion.insert({
    required String ref,
    required String instanceId,
    required String workId,
    this.starred = const Value.absent(),
    required String savedAt,
    required String payload,
    this.rowid = const Value.absent(),
  }) : ref = Value(ref),
       instanceId = Value(instanceId),
       workId = Value(workId),
       savedAt = Value(savedAt),
       payload = Value(payload);
  static Insertable<HostWork> custom({
    Expression<String>? ref,
    Expression<String>? instanceId,
    Expression<String>? workId,
    Expression<bool>? starred,
    Expression<String>? savedAt,
    Expression<String>? payload,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (ref != null) 'ref': ref,
      if (instanceId != null) 'instance_id': instanceId,
      if (workId != null) 'work_id': workId,
      if (starred != null) 'starred': starred,
      if (savedAt != null) 'saved_at': savedAt,
      if (payload != null) 'payload': payload,
      if (rowid != null) 'rowid': rowid,
    });
  }

  HostWorksCompanion copyWith({
    Value<String>? ref,
    Value<String>? instanceId,
    Value<String>? workId,
    Value<bool>? starred,
    Value<String>? savedAt,
    Value<String>? payload,
    Value<int>? rowid,
  }) {
    return HostWorksCompanion(
      ref: ref ?? this.ref,
      instanceId: instanceId ?? this.instanceId,
      workId: workId ?? this.workId,
      starred: starred ?? this.starred,
      savedAt: savedAt ?? this.savedAt,
      payload: payload ?? this.payload,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (ref.present) {
      map['ref'] = Variable<String>(ref.value);
    }
    if (instanceId.present) {
      map['instance_id'] = Variable<String>(instanceId.value);
    }
    if (workId.present) {
      map['work_id'] = Variable<String>(workId.value);
    }
    if (starred.present) {
      map['starred'] = Variable<bool>(starred.value);
    }
    if (savedAt.present) {
      map['saved_at'] = Variable<String>(savedAt.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HostWorksCompanion(')
          ..write('ref: $ref, ')
          ..write('instanceId: $instanceId, ')
          ..write('workId: $workId, ')
          ..write('starred: $starred, ')
          ..write('savedAt: $savedAt, ')
          ..write('payload: $payload, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $HostMediaTable extends HostMedia
    with TableInfo<$HostMediaTable, HostMediaData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HostMediaTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _workRefMeta = const VerificationMeta(
    'workRef',
  );
  @override
  late final GeneratedColumn<String> workRef = GeneratedColumn<String>(
    'work_ref',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES host_works (ref)',
    ),
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  @override
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [workRef, position, payload];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'host_media';
  @override
  VerificationContext validateIntegrity(
    Insertable<HostMediaData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('work_ref')) {
      context.handle(
        _workRefMeta,
        workRef.isAcceptableOrUnknown(data['work_ref']!, _workRefMeta),
      );
    } else if (isInserting) {
      context.missing(_workRefMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {workRef, position};
  @override
  HostMediaData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HostMediaData(
      workRef: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}work_ref'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      )!,
    );
  }

  @override
  $HostMediaTable createAlias(String alias) {
    return $HostMediaTable(attachedDatabase, alias);
  }
}

class HostMediaData extends DataClass implements Insertable<HostMediaData> {
  final String workRef;
  final int position;
  final String payload;
  const HostMediaData({
    required this.workRef,
    required this.position,
    required this.payload,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['work_ref'] = Variable<String>(workRef);
    map['position'] = Variable<int>(position);
    map['payload'] = Variable<String>(payload);
    return map;
  }

  HostMediaCompanion toCompanion(bool nullToAbsent) {
    return HostMediaCompanion(
      workRef: Value(workRef),
      position: Value(position),
      payload: Value(payload),
    );
  }

  factory HostMediaData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HostMediaData(
      workRef: serializer.fromJson<String>(json['workRef']),
      position: serializer.fromJson<int>(json['position']),
      payload: serializer.fromJson<String>(json['payload']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'workRef': serializer.toJson<String>(workRef),
      'position': serializer.toJson<int>(position),
      'payload': serializer.toJson<String>(payload),
    };
  }

  HostMediaData copyWith({String? workRef, int? position, String? payload}) =>
      HostMediaData(
        workRef: workRef ?? this.workRef,
        position: position ?? this.position,
        payload: payload ?? this.payload,
      );
  HostMediaData copyWithCompanion(HostMediaCompanion data) {
    return HostMediaData(
      workRef: data.workRef.present ? data.workRef.value : this.workRef,
      position: data.position.present ? data.position.value : this.position,
      payload: data.payload.present ? data.payload.value : this.payload,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HostMediaData(')
          ..write('workRef: $workRef, ')
          ..write('position: $position, ')
          ..write('payload: $payload')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(workRef, position, payload);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HostMediaData &&
          other.workRef == this.workRef &&
          other.position == this.position &&
          other.payload == this.payload);
}

class HostMediaCompanion extends UpdateCompanion<HostMediaData> {
  final Value<String> workRef;
  final Value<int> position;
  final Value<String> payload;
  final Value<int> rowid;
  const HostMediaCompanion({
    this.workRef = const Value.absent(),
    this.position = const Value.absent(),
    this.payload = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  HostMediaCompanion.insert({
    required String workRef,
    required int position,
    required String payload,
    this.rowid = const Value.absent(),
  }) : workRef = Value(workRef),
       position = Value(position),
       payload = Value(payload);
  static Insertable<HostMediaData> custom({
    Expression<String>? workRef,
    Expression<int>? position,
    Expression<String>? payload,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (workRef != null) 'work_ref': workRef,
      if (position != null) 'position': position,
      if (payload != null) 'payload': payload,
      if (rowid != null) 'rowid': rowid,
    });
  }

  HostMediaCompanion copyWith({
    Value<String>? workRef,
    Value<int>? position,
    Value<String>? payload,
    Value<int>? rowid,
  }) {
    return HostMediaCompanion(
      workRef: workRef ?? this.workRef,
      position: position ?? this.position,
      payload: payload ?? this.payload,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (workRef.present) {
      map['work_ref'] = Variable<String>(workRef.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HostMediaCompanion(')
          ..write('workRef: $workRef, ')
          ..write('position: $position, ')
          ..write('payload: $payload, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $HostCategoriesTable extends HostCategories
    with TableInfo<$HostCategoriesTable, HostCategory> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HostCategoriesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, name];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'host_categories';
  @override
  VerificationContext validateIntegrity(
    Insertable<HostCategory> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  HostCategory map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HostCategory(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
    );
  }

  @override
  $HostCategoriesTable createAlias(String alias) {
    return $HostCategoriesTable(attachedDatabase, alias);
  }
}

class HostCategory extends DataClass implements Insertable<HostCategory> {
  final String id;
  final String name;
  const HostCategory({required this.id, required this.name});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    return map;
  }

  HostCategoriesCompanion toCompanion(bool nullToAbsent) {
    return HostCategoriesCompanion(id: Value(id), name: Value(name));
  }

  factory HostCategory.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HostCategory(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
    };
  }

  HostCategory copyWith({String? id, String? name}) =>
      HostCategory(id: id ?? this.id, name: name ?? this.name);
  HostCategory copyWithCompanion(HostCategoriesCompanion data) {
    return HostCategory(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HostCategory(')
          ..write('id: $id, ')
          ..write('name: $name')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, name);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HostCategory && other.id == this.id && other.name == this.name);
}

class HostCategoriesCompanion extends UpdateCompanion<HostCategory> {
  final Value<String> id;
  final Value<String> name;
  final Value<int> rowid;
  const HostCategoriesCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  HostCategoriesCompanion.insert({
    required String id,
    required String name,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name);
  static Insertable<HostCategory> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (rowid != null) 'rowid': rowid,
    });
  }

  HostCategoriesCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<int>? rowid,
  }) {
    return HostCategoriesCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HostCategoriesCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $HostWorkCategoriesTable extends HostWorkCategories
    with TableInfo<$HostWorkCategoriesTable, HostWorkCategory> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HostWorkCategoriesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _workRefMeta = const VerificationMeta(
    'workRef',
  );
  @override
  late final GeneratedColumn<String> workRef = GeneratedColumn<String>(
    'work_ref',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES host_works (ref)',
    ),
  );
  static const VerificationMeta _categoryIdMeta = const VerificationMeta(
    'categoryId',
  );
  @override
  late final GeneratedColumn<String> categoryId = GeneratedColumn<String>(
    'category_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES host_categories (id)',
    ),
  );
  @override
  List<GeneratedColumn> get $columns => [workRef, categoryId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'host_work_categories';
  @override
  VerificationContext validateIntegrity(
    Insertable<HostWorkCategory> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('work_ref')) {
      context.handle(
        _workRefMeta,
        workRef.isAcceptableOrUnknown(data['work_ref']!, _workRefMeta),
      );
    } else if (isInserting) {
      context.missing(_workRefMeta);
    }
    if (data.containsKey('category_id')) {
      context.handle(
        _categoryIdMeta,
        categoryId.isAcceptableOrUnknown(data['category_id']!, _categoryIdMeta),
      );
    } else if (isInserting) {
      context.missing(_categoryIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {workRef, categoryId};
  @override
  HostWorkCategory map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HostWorkCategory(
      workRef: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}work_ref'],
      )!,
      categoryId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}category_id'],
      )!,
    );
  }

  @override
  $HostWorkCategoriesTable createAlias(String alias) {
    return $HostWorkCategoriesTable(attachedDatabase, alias);
  }
}

class HostWorkCategory extends DataClass
    implements Insertable<HostWorkCategory> {
  final String workRef;
  final String categoryId;
  const HostWorkCategory({required this.workRef, required this.categoryId});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['work_ref'] = Variable<String>(workRef);
    map['category_id'] = Variable<String>(categoryId);
    return map;
  }

  HostWorkCategoriesCompanion toCompanion(bool nullToAbsent) {
    return HostWorkCategoriesCompanion(
      workRef: Value(workRef),
      categoryId: Value(categoryId),
    );
  }

  factory HostWorkCategory.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HostWorkCategory(
      workRef: serializer.fromJson<String>(json['workRef']),
      categoryId: serializer.fromJson<String>(json['categoryId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'workRef': serializer.toJson<String>(workRef),
      'categoryId': serializer.toJson<String>(categoryId),
    };
  }

  HostWorkCategory copyWith({String? workRef, String? categoryId}) =>
      HostWorkCategory(
        workRef: workRef ?? this.workRef,
        categoryId: categoryId ?? this.categoryId,
      );
  HostWorkCategory copyWithCompanion(HostWorkCategoriesCompanion data) {
    return HostWorkCategory(
      workRef: data.workRef.present ? data.workRef.value : this.workRef,
      categoryId: data.categoryId.present
          ? data.categoryId.value
          : this.categoryId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HostWorkCategory(')
          ..write('workRef: $workRef, ')
          ..write('categoryId: $categoryId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(workRef, categoryId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HostWorkCategory &&
          other.workRef == this.workRef &&
          other.categoryId == this.categoryId);
}

class HostWorkCategoriesCompanion extends UpdateCompanion<HostWorkCategory> {
  final Value<String> workRef;
  final Value<String> categoryId;
  final Value<int> rowid;
  const HostWorkCategoriesCompanion({
    this.workRef = const Value.absent(),
    this.categoryId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  HostWorkCategoriesCompanion.insert({
    required String workRef,
    required String categoryId,
    this.rowid = const Value.absent(),
  }) : workRef = Value(workRef),
       categoryId = Value(categoryId);
  static Insertable<HostWorkCategory> custom({
    Expression<String>? workRef,
    Expression<String>? categoryId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (workRef != null) 'work_ref': workRef,
      if (categoryId != null) 'category_id': categoryId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  HostWorkCategoriesCompanion copyWith({
    Value<String>? workRef,
    Value<String>? categoryId,
    Value<int>? rowid,
  }) {
    return HostWorkCategoriesCompanion(
      workRef: workRef ?? this.workRef,
      categoryId: categoryId ?? this.categoryId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (workRef.present) {
      map['work_ref'] = Variable<String>(workRef.value);
    }
    if (categoryId.present) {
      map['category_id'] = Variable<String>(categoryId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HostWorkCategoriesCompanion(')
          ..write('workRef: $workRef, ')
          ..write('categoryId: $categoryId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $HostHistoryTable extends HostHistory
    with TableInfo<$HostHistoryTable, HostHistoryData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HostHistoryTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _scopeMeta = const VerificationMeta('scope');
  @override
  late final GeneratedColumn<String> scope = GeneratedColumn<String>(
    'scope',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  @override
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [scope, id, position, payload];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'host_history';
  @override
  VerificationContext validateIntegrity(
    Insertable<HostHistoryData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('scope')) {
      context.handle(
        _scopeMeta,
        scope.isAcceptableOrUnknown(data['scope']!, _scopeMeta),
      );
    } else if (isInserting) {
      context.missing(_scopeMeta);
    }
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {scope, id};
  @override
  HostHistoryData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HostHistoryData(
      scope: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}scope'],
      )!,
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      )!,
    );
  }

  @override
  $HostHistoryTable createAlias(String alias) {
    return $HostHistoryTable(attachedDatabase, alias);
  }
}

class HostHistoryData extends DataClass implements Insertable<HostHistoryData> {
  final String scope;
  final String id;
  final int position;
  final String payload;
  const HostHistoryData({
    required this.scope,
    required this.id,
    required this.position,
    required this.payload,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['scope'] = Variable<String>(scope);
    map['id'] = Variable<String>(id);
    map['position'] = Variable<int>(position);
    map['payload'] = Variable<String>(payload);
    return map;
  }

  HostHistoryCompanion toCompanion(bool nullToAbsent) {
    return HostHistoryCompanion(
      scope: Value(scope),
      id: Value(id),
      position: Value(position),
      payload: Value(payload),
    );
  }

  factory HostHistoryData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HostHistoryData(
      scope: serializer.fromJson<String>(json['scope']),
      id: serializer.fromJson<String>(json['id']),
      position: serializer.fromJson<int>(json['position']),
      payload: serializer.fromJson<String>(json['payload']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'scope': serializer.toJson<String>(scope),
      'id': serializer.toJson<String>(id),
      'position': serializer.toJson<int>(position),
      'payload': serializer.toJson<String>(payload),
    };
  }

  HostHistoryData copyWith({
    String? scope,
    String? id,
    int? position,
    String? payload,
  }) => HostHistoryData(
    scope: scope ?? this.scope,
    id: id ?? this.id,
    position: position ?? this.position,
    payload: payload ?? this.payload,
  );
  HostHistoryData copyWithCompanion(HostHistoryCompanion data) {
    return HostHistoryData(
      scope: data.scope.present ? data.scope.value : this.scope,
      id: data.id.present ? data.id.value : this.id,
      position: data.position.present ? data.position.value : this.position,
      payload: data.payload.present ? data.payload.value : this.payload,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HostHistoryData(')
          ..write('scope: $scope, ')
          ..write('id: $id, ')
          ..write('position: $position, ')
          ..write('payload: $payload')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(scope, id, position, payload);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HostHistoryData &&
          other.scope == this.scope &&
          other.id == this.id &&
          other.position == this.position &&
          other.payload == this.payload);
}

class HostHistoryCompanion extends UpdateCompanion<HostHistoryData> {
  final Value<String> scope;
  final Value<String> id;
  final Value<int> position;
  final Value<String> payload;
  final Value<int> rowid;
  const HostHistoryCompanion({
    this.scope = const Value.absent(),
    this.id = const Value.absent(),
    this.position = const Value.absent(),
    this.payload = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  HostHistoryCompanion.insert({
    required String scope,
    required String id,
    required int position,
    required String payload,
    this.rowid = const Value.absent(),
  }) : scope = Value(scope),
       id = Value(id),
       position = Value(position),
       payload = Value(payload);
  static Insertable<HostHistoryData> custom({
    Expression<String>? scope,
    Expression<String>? id,
    Expression<int>? position,
    Expression<String>? payload,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (scope != null) 'scope': scope,
      if (id != null) 'id': id,
      if (position != null) 'position': position,
      if (payload != null) 'payload': payload,
      if (rowid != null) 'rowid': rowid,
    });
  }

  HostHistoryCompanion copyWith({
    Value<String>? scope,
    Value<String>? id,
    Value<int>? position,
    Value<String>? payload,
    Value<int>? rowid,
  }) {
    return HostHistoryCompanion(
      scope: scope ?? this.scope,
      id: id ?? this.id,
      position: position ?? this.position,
      payload: payload ?? this.payload,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (scope.present) {
      map['scope'] = Variable<String>(scope.value);
    }
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HostHistoryCompanion(')
          ..write('scope: $scope, ')
          ..write('id: $id, ')
          ..write('position: $position, ')
          ..write('payload: $payload, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $HostSeenTable extends HostSeen
    with TableInfo<$HostSeenTable, HostSeenData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HostSeenTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _refMeta = const VerificationMeta('ref');
  @override
  late final GeneratedColumn<String> ref = GeneratedColumn<String>(
    'ref',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _instanceIdMeta = const VerificationMeta(
    'instanceId',
  );
  @override
  late final GeneratedColumn<String> instanceId = GeneratedColumn<String>(
    'instance_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _seenMeta = const VerificationMeta('seen');
  @override
  late final GeneratedColumn<bool> seen = GeneratedColumn<bool>(
    'seen',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("seen" IN (0, 1))',
    ),
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [ref, instanceId, seen, updatedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'host_seen';
  @override
  VerificationContext validateIntegrity(
    Insertable<HostSeenData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('ref')) {
      context.handle(
        _refMeta,
        ref.isAcceptableOrUnknown(data['ref']!, _refMeta),
      );
    } else if (isInserting) {
      context.missing(_refMeta);
    }
    if (data.containsKey('instance_id')) {
      context.handle(
        _instanceIdMeta,
        instanceId.isAcceptableOrUnknown(data['instance_id']!, _instanceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_instanceIdMeta);
    }
    if (data.containsKey('seen')) {
      context.handle(
        _seenMeta,
        seen.isAcceptableOrUnknown(data['seen']!, _seenMeta),
      );
    } else if (isInserting) {
      context.missing(_seenMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {ref};
  @override
  HostSeenData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HostSeenData(
      ref: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ref'],
      )!,
      instanceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}instance_id'],
      )!,
      seen: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}seen'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $HostSeenTable createAlias(String alias) {
    return $HostSeenTable(attachedDatabase, alias);
  }
}

class HostSeenData extends DataClass implements Insertable<HostSeenData> {
  final String ref;
  final String instanceId;
  final bool seen;
  final DateTime updatedAt;
  const HostSeenData({
    required this.ref,
    required this.instanceId,
    required this.seen,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['ref'] = Variable<String>(ref);
    map['instance_id'] = Variable<String>(instanceId);
    map['seen'] = Variable<bool>(seen);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  HostSeenCompanion toCompanion(bool nullToAbsent) {
    return HostSeenCompanion(
      ref: Value(ref),
      instanceId: Value(instanceId),
      seen: Value(seen),
      updatedAt: Value(updatedAt),
    );
  }

  factory HostSeenData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HostSeenData(
      ref: serializer.fromJson<String>(json['ref']),
      instanceId: serializer.fromJson<String>(json['instanceId']),
      seen: serializer.fromJson<bool>(json['seen']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'ref': serializer.toJson<String>(ref),
      'instanceId': serializer.toJson<String>(instanceId),
      'seen': serializer.toJson<bool>(seen),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  HostSeenData copyWith({
    String? ref,
    String? instanceId,
    bool? seen,
    DateTime? updatedAt,
  }) => HostSeenData(
    ref: ref ?? this.ref,
    instanceId: instanceId ?? this.instanceId,
    seen: seen ?? this.seen,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  HostSeenData copyWithCompanion(HostSeenCompanion data) {
    return HostSeenData(
      ref: data.ref.present ? data.ref.value : this.ref,
      instanceId: data.instanceId.present
          ? data.instanceId.value
          : this.instanceId,
      seen: data.seen.present ? data.seen.value : this.seen,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HostSeenData(')
          ..write('ref: $ref, ')
          ..write('instanceId: $instanceId, ')
          ..write('seen: $seen, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(ref, instanceId, seen, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HostSeenData &&
          other.ref == this.ref &&
          other.instanceId == this.instanceId &&
          other.seen == this.seen &&
          other.updatedAt == this.updatedAt);
}

class HostSeenCompanion extends UpdateCompanion<HostSeenData> {
  final Value<String> ref;
  final Value<String> instanceId;
  final Value<bool> seen;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const HostSeenCompanion({
    this.ref = const Value.absent(),
    this.instanceId = const Value.absent(),
    this.seen = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  HostSeenCompanion.insert({
    required String ref,
    required String instanceId,
    required bool seen,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : ref = Value(ref),
       instanceId = Value(instanceId),
       seen = Value(seen),
       updatedAt = Value(updatedAt);
  static Insertable<HostSeenData> custom({
    Expression<String>? ref,
    Expression<String>? instanceId,
    Expression<bool>? seen,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (ref != null) 'ref': ref,
      if (instanceId != null) 'instance_id': instanceId,
      if (seen != null) 'seen': seen,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  HostSeenCompanion copyWith({
    Value<String>? ref,
    Value<String>? instanceId,
    Value<bool>? seen,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return HostSeenCompanion(
      ref: ref ?? this.ref,
      instanceId: instanceId ?? this.instanceId,
      seen: seen ?? this.seen,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (ref.present) {
      map['ref'] = Variable<String>(ref.value);
    }
    if (instanceId.present) {
      map['instance_id'] = Variable<String>(instanceId.value);
    }
    if (seen.present) {
      map['seen'] = Variable<bool>(seen.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HostSeenCompanion(')
          ..write('ref: $ref, ')
          ..write('instanceId: $instanceId, ')
          ..write('seen: $seen, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $HostDownloadsTable extends HostDownloads
    with TableInfo<$HostDownloadsTable, HostDownload> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HostDownloadsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _instanceIdMeta = const VerificationMeta(
    'instanceId',
  );
  @override
  late final GeneratedColumn<String> instanceId = GeneratedColumn<String>(
    'instance_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _workIdMeta = const VerificationMeta('workId');
  @override
  late final GeneratedColumn<String> workId = GeneratedColumn<String>(
    'work_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  @override
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, instanceId, workId, payload];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'host_downloads';
  @override
  VerificationContext validateIntegrity(
    Insertable<HostDownload> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('instance_id')) {
      context.handle(
        _instanceIdMeta,
        instanceId.isAcceptableOrUnknown(data['instance_id']!, _instanceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_instanceIdMeta);
    }
    if (data.containsKey('work_id')) {
      context.handle(
        _workIdMeta,
        workId.isAcceptableOrUnknown(data['work_id']!, _workIdMeta),
      );
    } else if (isInserting) {
      context.missing(_workIdMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  HostDownload map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HostDownload(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      instanceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}instance_id'],
      )!,
      workId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}work_id'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      )!,
    );
  }

  @override
  $HostDownloadsTable createAlias(String alias) {
    return $HostDownloadsTable(attachedDatabase, alias);
  }
}

class HostDownload extends DataClass implements Insertable<HostDownload> {
  final String id;
  final String instanceId;
  final String workId;
  final String payload;
  const HostDownload({
    required this.id,
    required this.instanceId,
    required this.workId,
    required this.payload,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['instance_id'] = Variable<String>(instanceId);
    map['work_id'] = Variable<String>(workId);
    map['payload'] = Variable<String>(payload);
    return map;
  }

  HostDownloadsCompanion toCompanion(bool nullToAbsent) {
    return HostDownloadsCompanion(
      id: Value(id),
      instanceId: Value(instanceId),
      workId: Value(workId),
      payload: Value(payload),
    );
  }

  factory HostDownload.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HostDownload(
      id: serializer.fromJson<String>(json['id']),
      instanceId: serializer.fromJson<String>(json['instanceId']),
      workId: serializer.fromJson<String>(json['workId']),
      payload: serializer.fromJson<String>(json['payload']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'instanceId': serializer.toJson<String>(instanceId),
      'workId': serializer.toJson<String>(workId),
      'payload': serializer.toJson<String>(payload),
    };
  }

  HostDownload copyWith({
    String? id,
    String? instanceId,
    String? workId,
    String? payload,
  }) => HostDownload(
    id: id ?? this.id,
    instanceId: instanceId ?? this.instanceId,
    workId: workId ?? this.workId,
    payload: payload ?? this.payload,
  );
  HostDownload copyWithCompanion(HostDownloadsCompanion data) {
    return HostDownload(
      id: data.id.present ? data.id.value : this.id,
      instanceId: data.instanceId.present
          ? data.instanceId.value
          : this.instanceId,
      workId: data.workId.present ? data.workId.value : this.workId,
      payload: data.payload.present ? data.payload.value : this.payload,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HostDownload(')
          ..write('id: $id, ')
          ..write('instanceId: $instanceId, ')
          ..write('workId: $workId, ')
          ..write('payload: $payload')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, instanceId, workId, payload);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HostDownload &&
          other.id == this.id &&
          other.instanceId == this.instanceId &&
          other.workId == this.workId &&
          other.payload == this.payload);
}

class HostDownloadsCompanion extends UpdateCompanion<HostDownload> {
  final Value<String> id;
  final Value<String> instanceId;
  final Value<String> workId;
  final Value<String> payload;
  final Value<int> rowid;
  const HostDownloadsCompanion({
    this.id = const Value.absent(),
    this.instanceId = const Value.absent(),
    this.workId = const Value.absent(),
    this.payload = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  HostDownloadsCompanion.insert({
    required String id,
    required String instanceId,
    required String workId,
    required String payload,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       instanceId = Value(instanceId),
       workId = Value(workId),
       payload = Value(payload);
  static Insertable<HostDownload> custom({
    Expression<String>? id,
    Expression<String>? instanceId,
    Expression<String>? workId,
    Expression<String>? payload,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (instanceId != null) 'instance_id': instanceId,
      if (workId != null) 'work_id': workId,
      if (payload != null) 'payload': payload,
      if (rowid != null) 'rowid': rowid,
    });
  }

  HostDownloadsCompanion copyWith({
    Value<String>? id,
    Value<String>? instanceId,
    Value<String>? workId,
    Value<String>? payload,
    Value<int>? rowid,
  }) {
    return HostDownloadsCompanion(
      id: id ?? this.id,
      instanceId: instanceId ?? this.instanceId,
      workId: workId ?? this.workId,
      payload: payload ?? this.payload,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (instanceId.present) {
      map['instance_id'] = Variable<String>(instanceId.value);
    }
    if (workId.present) {
      map['work_id'] = Variable<String>(workId.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HostDownloadsCompanion(')
          ..write('id: $id, ')
          ..write('instanceId: $instanceId, ')
          ..write('workId: $workId, ')
          ..write('payload: $payload, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$HostDatabase extends GeneratedDatabase {
  _$HostDatabase(QueryExecutor e) : super(e);
  $HostDatabaseManager get managers => $HostDatabaseManager(this);
  late final $HostDocumentsTable hostDocuments = $HostDocumentsTable(this);
  late final $HostCreatorsTable hostCreators = $HostCreatorsTable(this);
  late final $HostAccountsTable hostAccounts = $HostAccountsTable(this);
  late final $HostCreatorAccountsTable hostCreatorAccounts =
      $HostCreatorAccountsTable(this);
  late final $HostWorksTable hostWorks = $HostWorksTable(this);
  late final $HostMediaTable hostMedia = $HostMediaTable(this);
  late final $HostCategoriesTable hostCategories = $HostCategoriesTable(this);
  late final $HostWorkCategoriesTable hostWorkCategories =
      $HostWorkCategoriesTable(this);
  late final $HostHistoryTable hostHistory = $HostHistoryTable(this);
  late final $HostSeenTable hostSeen = $HostSeenTable(this);
  late final $HostDownloadsTable hostDownloads = $HostDownloadsTable(this);
  late final Index hostSeenInstance = Index(
    'host_seen_instance',
    'CREATE INDEX host_seen_instance ON host_seen (instance_id)',
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    hostDocuments,
    hostCreators,
    hostAccounts,
    hostCreatorAccounts,
    hostWorks,
    hostMedia,
    hostCategories,
    hostWorkCategories,
    hostHistory,
    hostSeen,
    hostDownloads,
    hostSeenInstance,
  ];
}

typedef $$HostDocumentsTableCreateCompanionBuilder =
    HostDocumentsCompanion Function({
      required String scope,
      required String payload,
      Value<int> rowid,
    });
typedef $$HostDocumentsTableUpdateCompanionBuilder =
    HostDocumentsCompanion Function({
      Value<String> scope,
      Value<String> payload,
      Value<int> rowid,
    });

class $$HostDocumentsTableFilterComposer
    extends Composer<_$HostDatabase, $HostDocumentsTable> {
  $$HostDocumentsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get scope => $composableBuilder(
    column: $table.scope,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );
}

class $$HostDocumentsTableOrderingComposer
    extends Composer<_$HostDatabase, $HostDocumentsTable> {
  $$HostDocumentsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get scope => $composableBuilder(
    column: $table.scope,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$HostDocumentsTableAnnotationComposer
    extends Composer<_$HostDatabase, $HostDocumentsTable> {
  $$HostDocumentsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get scope =>
      $composableBuilder(column: $table.scope, builder: (column) => column);

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);
}

class $$HostDocumentsTableTableManager
    extends
        RootTableManager<
          _$HostDatabase,
          $HostDocumentsTable,
          HostDocument,
          $$HostDocumentsTableFilterComposer,
          $$HostDocumentsTableOrderingComposer,
          $$HostDocumentsTableAnnotationComposer,
          $$HostDocumentsTableCreateCompanionBuilder,
          $$HostDocumentsTableUpdateCompanionBuilder,
          (
            HostDocument,
            BaseReferences<_$HostDatabase, $HostDocumentsTable, HostDocument>,
          ),
          HostDocument,
          PrefetchHooks Function()
        > {
  $$HostDocumentsTableTableManager(_$HostDatabase db, $HostDocumentsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HostDocumentsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HostDocumentsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HostDocumentsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> scope = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => HostDocumentsCompanion(
                scope: scope,
                payload: payload,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String scope,
                required String payload,
                Value<int> rowid = const Value.absent(),
              }) => HostDocumentsCompanion.insert(
                scope: scope,
                payload: payload,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$HostDocumentsTableProcessedTableManager =
    ProcessedTableManager<
      _$HostDatabase,
      $HostDocumentsTable,
      HostDocument,
      $$HostDocumentsTableFilterComposer,
      $$HostDocumentsTableOrderingComposer,
      $$HostDocumentsTableAnnotationComposer,
      $$HostDocumentsTableCreateCompanionBuilder,
      $$HostDocumentsTableUpdateCompanionBuilder,
      (
        HostDocument,
        BaseReferences<_$HostDatabase, $HostDocumentsTable, HostDocument>,
      ),
      HostDocument,
      PrefetchHooks Function()
    >;
typedef $$HostCreatorsTableCreateCompanionBuilder =
    HostCreatorsCompanion Function({
      required String id,
      required String payload,
      Value<int> rowid,
    });
typedef $$HostCreatorsTableUpdateCompanionBuilder =
    HostCreatorsCompanion Function({
      Value<String> id,
      Value<String> payload,
      Value<int> rowid,
    });

final class $$HostCreatorsTableReferences
    extends BaseReferences<_$HostDatabase, $HostCreatorsTable, HostCreator> {
  $$HostCreatorsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<
    $HostCreatorAccountsTable,
    List<HostCreatorAccount>
  >
  _hostCreatorAccountsRefsTable(_$HostDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.hostCreatorAccounts,
        aliasName: $_aliasNameGenerator(
          db.hostCreators.id,
          db.hostCreatorAccounts.creatorId,
        ),
      );

  $$HostCreatorAccountsTableProcessedTableManager get hostCreatorAccountsRefs {
    final manager = $$HostCreatorAccountsTableTableManager(
      $_db,
      $_db.hostCreatorAccounts,
    ).filter((f) => f.creatorId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(
      _hostCreatorAccountsRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$HostCreatorsTableFilterComposer
    extends Composer<_$HostDatabase, $HostCreatorsTable> {
  $$HostCreatorsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> hostCreatorAccountsRefs(
    Expression<bool> Function($$HostCreatorAccountsTableFilterComposer f) f,
  ) {
    final $$HostCreatorAccountsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.hostCreatorAccounts,
      getReferencedColumn: (t) => t.creatorId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostCreatorAccountsTableFilterComposer(
            $db: $db,
            $table: $db.hostCreatorAccounts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$HostCreatorsTableOrderingComposer
    extends Composer<_$HostDatabase, $HostCreatorsTable> {
  $$HostCreatorsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$HostCreatorsTableAnnotationComposer
    extends Composer<_$HostDatabase, $HostCreatorsTable> {
  $$HostCreatorsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);

  Expression<T> hostCreatorAccountsRefs<T extends Object>(
    Expression<T> Function($$HostCreatorAccountsTableAnnotationComposer a) f,
  ) {
    final $$HostCreatorAccountsTableAnnotationComposer composer =
        $composerBuilder(
          composer: this,
          getCurrentColumn: (t) => t.id,
          referencedTable: $db.hostCreatorAccounts,
          getReferencedColumn: (t) => t.creatorId,
          builder:
              (
                joinBuilder, {
                $addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer,
              }) => $$HostCreatorAccountsTableAnnotationComposer(
                $db: $db,
                $table: $db.hostCreatorAccounts,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer:
                    $removeJoinBuilderFromRootComposer,
              ),
        );
    return f(composer);
  }
}

class $$HostCreatorsTableTableManager
    extends
        RootTableManager<
          _$HostDatabase,
          $HostCreatorsTable,
          HostCreator,
          $$HostCreatorsTableFilterComposer,
          $$HostCreatorsTableOrderingComposer,
          $$HostCreatorsTableAnnotationComposer,
          $$HostCreatorsTableCreateCompanionBuilder,
          $$HostCreatorsTableUpdateCompanionBuilder,
          (HostCreator, $$HostCreatorsTableReferences),
          HostCreator,
          PrefetchHooks Function({bool hostCreatorAccountsRefs})
        > {
  $$HostCreatorsTableTableManager(_$HostDatabase db, $HostCreatorsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HostCreatorsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HostCreatorsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HostCreatorsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) =>
                  HostCreatorsCompanion(id: id, payload: payload, rowid: rowid),
          createCompanionCallback:
              ({
                required String id,
                required String payload,
                Value<int> rowid = const Value.absent(),
              }) => HostCreatorsCompanion.insert(
                id: id,
                payload: payload,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$HostCreatorsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({hostCreatorAccountsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [
                if (hostCreatorAccountsRefs) db.hostCreatorAccounts,
              ],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (hostCreatorAccountsRefs)
                    await $_getPrefetchedData<
                      HostCreator,
                      $HostCreatorsTable,
                      HostCreatorAccount
                    >(
                      currentTable: table,
                      referencedTable: $$HostCreatorsTableReferences
                          ._hostCreatorAccountsRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$HostCreatorsTableReferences(
                            db,
                            table,
                            p0,
                          ).hostCreatorAccountsRefs,
                      referencedItemsForCurrentItem: (item, referencedItems) =>
                          referencedItems.where((e) => e.creatorId == item.id),
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$HostCreatorsTableProcessedTableManager =
    ProcessedTableManager<
      _$HostDatabase,
      $HostCreatorsTable,
      HostCreator,
      $$HostCreatorsTableFilterComposer,
      $$HostCreatorsTableOrderingComposer,
      $$HostCreatorsTableAnnotationComposer,
      $$HostCreatorsTableCreateCompanionBuilder,
      $$HostCreatorsTableUpdateCompanionBuilder,
      (HostCreator, $$HostCreatorsTableReferences),
      HostCreator,
      PrefetchHooks Function({bool hostCreatorAccountsRefs})
    >;
typedef $$HostAccountsTableCreateCompanionBuilder =
    HostAccountsCompanion Function({
      required String id,
      required String identity,
      required String instanceId,
      required String payload,
      Value<int> rowid,
    });
typedef $$HostAccountsTableUpdateCompanionBuilder =
    HostAccountsCompanion Function({
      Value<String> id,
      Value<String> identity,
      Value<String> instanceId,
      Value<String> payload,
      Value<int> rowid,
    });

final class $$HostAccountsTableReferences
    extends BaseReferences<_$HostDatabase, $HostAccountsTable, HostAccount> {
  $$HostAccountsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<
    $HostCreatorAccountsTable,
    List<HostCreatorAccount>
  >
  _hostCreatorAccountsRefsTable(_$HostDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.hostCreatorAccounts,
        aliasName: $_aliasNameGenerator(
          db.hostAccounts.id,
          db.hostCreatorAccounts.accountId,
        ),
      );

  $$HostCreatorAccountsTableProcessedTableManager get hostCreatorAccountsRefs {
    final manager = $$HostCreatorAccountsTableTableManager(
      $_db,
      $_db.hostCreatorAccounts,
    ).filter((f) => f.accountId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(
      _hostCreatorAccountsRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$HostAccountsTableFilterComposer
    extends Composer<_$HostDatabase, $HostAccountsTable> {
  $$HostAccountsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get identity => $composableBuilder(
    column: $table.identity,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get instanceId => $composableBuilder(
    column: $table.instanceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> hostCreatorAccountsRefs(
    Expression<bool> Function($$HostCreatorAccountsTableFilterComposer f) f,
  ) {
    final $$HostCreatorAccountsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.hostCreatorAccounts,
      getReferencedColumn: (t) => t.accountId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostCreatorAccountsTableFilterComposer(
            $db: $db,
            $table: $db.hostCreatorAccounts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$HostAccountsTableOrderingComposer
    extends Composer<_$HostDatabase, $HostAccountsTable> {
  $$HostAccountsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get identity => $composableBuilder(
    column: $table.identity,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get instanceId => $composableBuilder(
    column: $table.instanceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$HostAccountsTableAnnotationComposer
    extends Composer<_$HostDatabase, $HostAccountsTable> {
  $$HostAccountsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get identity =>
      $composableBuilder(column: $table.identity, builder: (column) => column);

  GeneratedColumn<String> get instanceId => $composableBuilder(
    column: $table.instanceId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);

  Expression<T> hostCreatorAccountsRefs<T extends Object>(
    Expression<T> Function($$HostCreatorAccountsTableAnnotationComposer a) f,
  ) {
    final $$HostCreatorAccountsTableAnnotationComposer composer =
        $composerBuilder(
          composer: this,
          getCurrentColumn: (t) => t.id,
          referencedTable: $db.hostCreatorAccounts,
          getReferencedColumn: (t) => t.accountId,
          builder:
              (
                joinBuilder, {
                $addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer,
              }) => $$HostCreatorAccountsTableAnnotationComposer(
                $db: $db,
                $table: $db.hostCreatorAccounts,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer:
                    $removeJoinBuilderFromRootComposer,
              ),
        );
    return f(composer);
  }
}

class $$HostAccountsTableTableManager
    extends
        RootTableManager<
          _$HostDatabase,
          $HostAccountsTable,
          HostAccount,
          $$HostAccountsTableFilterComposer,
          $$HostAccountsTableOrderingComposer,
          $$HostAccountsTableAnnotationComposer,
          $$HostAccountsTableCreateCompanionBuilder,
          $$HostAccountsTableUpdateCompanionBuilder,
          (HostAccount, $$HostAccountsTableReferences),
          HostAccount,
          PrefetchHooks Function({bool hostCreatorAccountsRefs})
        > {
  $$HostAccountsTableTableManager(_$HostDatabase db, $HostAccountsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HostAccountsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HostAccountsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HostAccountsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> identity = const Value.absent(),
                Value<String> instanceId = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => HostAccountsCompanion(
                id: id,
                identity: identity,
                instanceId: instanceId,
                payload: payload,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String identity,
                required String instanceId,
                required String payload,
                Value<int> rowid = const Value.absent(),
              }) => HostAccountsCompanion.insert(
                id: id,
                identity: identity,
                instanceId: instanceId,
                payload: payload,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$HostAccountsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({hostCreatorAccountsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [
                if (hostCreatorAccountsRefs) db.hostCreatorAccounts,
              ],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (hostCreatorAccountsRefs)
                    await $_getPrefetchedData<
                      HostAccount,
                      $HostAccountsTable,
                      HostCreatorAccount
                    >(
                      currentTable: table,
                      referencedTable: $$HostAccountsTableReferences
                          ._hostCreatorAccountsRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$HostAccountsTableReferences(
                            db,
                            table,
                            p0,
                          ).hostCreatorAccountsRefs,
                      referencedItemsForCurrentItem: (item, referencedItems) =>
                          referencedItems.where((e) => e.accountId == item.id),
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$HostAccountsTableProcessedTableManager =
    ProcessedTableManager<
      _$HostDatabase,
      $HostAccountsTable,
      HostAccount,
      $$HostAccountsTableFilterComposer,
      $$HostAccountsTableOrderingComposer,
      $$HostAccountsTableAnnotationComposer,
      $$HostAccountsTableCreateCompanionBuilder,
      $$HostAccountsTableUpdateCompanionBuilder,
      (HostAccount, $$HostAccountsTableReferences),
      HostAccount,
      PrefetchHooks Function({bool hostCreatorAccountsRefs})
    >;
typedef $$HostCreatorAccountsTableCreateCompanionBuilder =
    HostCreatorAccountsCompanion Function({
      required String creatorId,
      required String accountId,
      Value<int> rowid,
    });
typedef $$HostCreatorAccountsTableUpdateCompanionBuilder =
    HostCreatorAccountsCompanion Function({
      Value<String> creatorId,
      Value<String> accountId,
      Value<int> rowid,
    });

final class $$HostCreatorAccountsTableReferences
    extends
        BaseReferences<
          _$HostDatabase,
          $HostCreatorAccountsTable,
          HostCreatorAccount
        > {
  $$HostCreatorAccountsTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static $HostCreatorsTable _creatorIdTable(_$HostDatabase db) =>
      db.hostCreators.createAlias(
        $_aliasNameGenerator(
          db.hostCreatorAccounts.creatorId,
          db.hostCreators.id,
        ),
      );

  $$HostCreatorsTableProcessedTableManager get creatorId {
    final $_column = $_itemColumn<String>('creator_id')!;

    final manager = $$HostCreatorsTableTableManager(
      $_db,
      $_db.hostCreators,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_creatorIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static $HostAccountsTable _accountIdTable(_$HostDatabase db) =>
      db.hostAccounts.createAlias(
        $_aliasNameGenerator(
          db.hostCreatorAccounts.accountId,
          db.hostAccounts.id,
        ),
      );

  $$HostAccountsTableProcessedTableManager get accountId {
    final $_column = $_itemColumn<String>('account_id')!;

    final manager = $$HostAccountsTableTableManager(
      $_db,
      $_db.hostAccounts,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_accountIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$HostCreatorAccountsTableFilterComposer
    extends Composer<_$HostDatabase, $HostCreatorAccountsTable> {
  $$HostCreatorAccountsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  $$HostCreatorsTableFilterComposer get creatorId {
    final $$HostCreatorsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.creatorId,
      referencedTable: $db.hostCreators,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostCreatorsTableFilterComposer(
            $db: $db,
            $table: $db.hostCreators,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$HostAccountsTableFilterComposer get accountId {
    final $$HostAccountsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.accountId,
      referencedTable: $db.hostAccounts,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostAccountsTableFilterComposer(
            $db: $db,
            $table: $db.hostAccounts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$HostCreatorAccountsTableOrderingComposer
    extends Composer<_$HostDatabase, $HostCreatorAccountsTable> {
  $$HostCreatorAccountsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  $$HostCreatorsTableOrderingComposer get creatorId {
    final $$HostCreatorsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.creatorId,
      referencedTable: $db.hostCreators,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostCreatorsTableOrderingComposer(
            $db: $db,
            $table: $db.hostCreators,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$HostAccountsTableOrderingComposer get accountId {
    final $$HostAccountsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.accountId,
      referencedTable: $db.hostAccounts,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostAccountsTableOrderingComposer(
            $db: $db,
            $table: $db.hostAccounts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$HostCreatorAccountsTableAnnotationComposer
    extends Composer<_$HostDatabase, $HostCreatorAccountsTable> {
  $$HostCreatorAccountsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  $$HostCreatorsTableAnnotationComposer get creatorId {
    final $$HostCreatorsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.creatorId,
      referencedTable: $db.hostCreators,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostCreatorsTableAnnotationComposer(
            $db: $db,
            $table: $db.hostCreators,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$HostAccountsTableAnnotationComposer get accountId {
    final $$HostAccountsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.accountId,
      referencedTable: $db.hostAccounts,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostAccountsTableAnnotationComposer(
            $db: $db,
            $table: $db.hostAccounts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$HostCreatorAccountsTableTableManager
    extends
        RootTableManager<
          _$HostDatabase,
          $HostCreatorAccountsTable,
          HostCreatorAccount,
          $$HostCreatorAccountsTableFilterComposer,
          $$HostCreatorAccountsTableOrderingComposer,
          $$HostCreatorAccountsTableAnnotationComposer,
          $$HostCreatorAccountsTableCreateCompanionBuilder,
          $$HostCreatorAccountsTableUpdateCompanionBuilder,
          (HostCreatorAccount, $$HostCreatorAccountsTableReferences),
          HostCreatorAccount,
          PrefetchHooks Function({bool creatorId, bool accountId})
        > {
  $$HostCreatorAccountsTableTableManager(
    _$HostDatabase db,
    $HostCreatorAccountsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HostCreatorAccountsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HostCreatorAccountsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$HostCreatorAccountsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> creatorId = const Value.absent(),
                Value<String> accountId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => HostCreatorAccountsCompanion(
                creatorId: creatorId,
                accountId: accountId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String creatorId,
                required String accountId,
                Value<int> rowid = const Value.absent(),
              }) => HostCreatorAccountsCompanion.insert(
                creatorId: creatorId,
                accountId: accountId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$HostCreatorAccountsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({creatorId = false, accountId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (creatorId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.creatorId,
                                referencedTable:
                                    $$HostCreatorAccountsTableReferences
                                        ._creatorIdTable(db),
                                referencedColumn:
                                    $$HostCreatorAccountsTableReferences
                                        ._creatorIdTable(db)
                                        .id,
                              )
                              as T;
                    }
                    if (accountId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.accountId,
                                referencedTable:
                                    $$HostCreatorAccountsTableReferences
                                        ._accountIdTable(db),
                                referencedColumn:
                                    $$HostCreatorAccountsTableReferences
                                        ._accountIdTable(db)
                                        .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$HostCreatorAccountsTableProcessedTableManager =
    ProcessedTableManager<
      _$HostDatabase,
      $HostCreatorAccountsTable,
      HostCreatorAccount,
      $$HostCreatorAccountsTableFilterComposer,
      $$HostCreatorAccountsTableOrderingComposer,
      $$HostCreatorAccountsTableAnnotationComposer,
      $$HostCreatorAccountsTableCreateCompanionBuilder,
      $$HostCreatorAccountsTableUpdateCompanionBuilder,
      (HostCreatorAccount, $$HostCreatorAccountsTableReferences),
      HostCreatorAccount,
      PrefetchHooks Function({bool creatorId, bool accountId})
    >;
typedef $$HostWorksTableCreateCompanionBuilder =
    HostWorksCompanion Function({
      required String ref,
      required String instanceId,
      required String workId,
      Value<bool> starred,
      required String savedAt,
      required String payload,
      Value<int> rowid,
    });
typedef $$HostWorksTableUpdateCompanionBuilder =
    HostWorksCompanion Function({
      Value<String> ref,
      Value<String> instanceId,
      Value<String> workId,
      Value<bool> starred,
      Value<String> savedAt,
      Value<String> payload,
      Value<int> rowid,
    });

final class $$HostWorksTableReferences
    extends BaseReferences<_$HostDatabase, $HostWorksTable, HostWork> {
  $$HostWorksTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$HostMediaTable, List<HostMediaData>>
  _hostMediaRefsTable(_$HostDatabase db) => MultiTypedResultKey.fromTable(
    db.hostMedia,
    aliasName: $_aliasNameGenerator(db.hostWorks.ref, db.hostMedia.workRef),
  );

  $$HostMediaTableProcessedTableManager get hostMediaRefs {
    final manager = $$HostMediaTableTableManager(
      $_db,
      $_db.hostMedia,
    ).filter((f) => f.workRef.ref.sqlEquals($_itemColumn<String>('ref')!));

    final cache = $_typedResult.readTableOrNull(_hostMediaRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<$HostWorkCategoriesTable, List<HostWorkCategory>>
  _hostWorkCategoriesRefsTable(_$HostDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.hostWorkCategories,
        aliasName: $_aliasNameGenerator(
          db.hostWorks.ref,
          db.hostWorkCategories.workRef,
        ),
      );

  $$HostWorkCategoriesTableProcessedTableManager get hostWorkCategoriesRefs {
    final manager = $$HostWorkCategoriesTableTableManager(
      $_db,
      $_db.hostWorkCategories,
    ).filter((f) => f.workRef.ref.sqlEquals($_itemColumn<String>('ref')!));

    final cache = $_typedResult.readTableOrNull(
      _hostWorkCategoriesRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$HostWorksTableFilterComposer
    extends Composer<_$HostDatabase, $HostWorksTable> {
  $$HostWorksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get ref => $composableBuilder(
    column: $table.ref,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get instanceId => $composableBuilder(
    column: $table.instanceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get workId => $composableBuilder(
    column: $table.workId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get starred => $composableBuilder(
    column: $table.starred,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get savedAt => $composableBuilder(
    column: $table.savedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> hostMediaRefs(
    Expression<bool> Function($$HostMediaTableFilterComposer f) f,
  ) {
    final $$HostMediaTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.ref,
      referencedTable: $db.hostMedia,
      getReferencedColumn: (t) => t.workRef,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostMediaTableFilterComposer(
            $db: $db,
            $table: $db.hostMedia,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> hostWorkCategoriesRefs(
    Expression<bool> Function($$HostWorkCategoriesTableFilterComposer f) f,
  ) {
    final $$HostWorkCategoriesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.ref,
      referencedTable: $db.hostWorkCategories,
      getReferencedColumn: (t) => t.workRef,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostWorkCategoriesTableFilterComposer(
            $db: $db,
            $table: $db.hostWorkCategories,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$HostWorksTableOrderingComposer
    extends Composer<_$HostDatabase, $HostWorksTable> {
  $$HostWorksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get ref => $composableBuilder(
    column: $table.ref,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get instanceId => $composableBuilder(
    column: $table.instanceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get workId => $composableBuilder(
    column: $table.workId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get starred => $composableBuilder(
    column: $table.starred,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get savedAt => $composableBuilder(
    column: $table.savedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$HostWorksTableAnnotationComposer
    extends Composer<_$HostDatabase, $HostWorksTable> {
  $$HostWorksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get ref =>
      $composableBuilder(column: $table.ref, builder: (column) => column);

  GeneratedColumn<String> get instanceId => $composableBuilder(
    column: $table.instanceId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get workId =>
      $composableBuilder(column: $table.workId, builder: (column) => column);

  GeneratedColumn<bool> get starred =>
      $composableBuilder(column: $table.starred, builder: (column) => column);

  GeneratedColumn<String> get savedAt =>
      $composableBuilder(column: $table.savedAt, builder: (column) => column);

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);

  Expression<T> hostMediaRefs<T extends Object>(
    Expression<T> Function($$HostMediaTableAnnotationComposer a) f,
  ) {
    final $$HostMediaTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.ref,
      referencedTable: $db.hostMedia,
      getReferencedColumn: (t) => t.workRef,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostMediaTableAnnotationComposer(
            $db: $db,
            $table: $db.hostMedia,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> hostWorkCategoriesRefs<T extends Object>(
    Expression<T> Function($$HostWorkCategoriesTableAnnotationComposer a) f,
  ) {
    final $$HostWorkCategoriesTableAnnotationComposer composer =
        $composerBuilder(
          composer: this,
          getCurrentColumn: (t) => t.ref,
          referencedTable: $db.hostWorkCategories,
          getReferencedColumn: (t) => t.workRef,
          builder:
              (
                joinBuilder, {
                $addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer,
              }) => $$HostWorkCategoriesTableAnnotationComposer(
                $db: $db,
                $table: $db.hostWorkCategories,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer:
                    $removeJoinBuilderFromRootComposer,
              ),
        );
    return f(composer);
  }
}

class $$HostWorksTableTableManager
    extends
        RootTableManager<
          _$HostDatabase,
          $HostWorksTable,
          HostWork,
          $$HostWorksTableFilterComposer,
          $$HostWorksTableOrderingComposer,
          $$HostWorksTableAnnotationComposer,
          $$HostWorksTableCreateCompanionBuilder,
          $$HostWorksTableUpdateCompanionBuilder,
          (HostWork, $$HostWorksTableReferences),
          HostWork,
          PrefetchHooks Function({
            bool hostMediaRefs,
            bool hostWorkCategoriesRefs,
          })
        > {
  $$HostWorksTableTableManager(_$HostDatabase db, $HostWorksTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HostWorksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HostWorksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HostWorksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> ref = const Value.absent(),
                Value<String> instanceId = const Value.absent(),
                Value<String> workId = const Value.absent(),
                Value<bool> starred = const Value.absent(),
                Value<String> savedAt = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => HostWorksCompanion(
                ref: ref,
                instanceId: instanceId,
                workId: workId,
                starred: starred,
                savedAt: savedAt,
                payload: payload,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String ref,
                required String instanceId,
                required String workId,
                Value<bool> starred = const Value.absent(),
                required String savedAt,
                required String payload,
                Value<int> rowid = const Value.absent(),
              }) => HostWorksCompanion.insert(
                ref: ref,
                instanceId: instanceId,
                workId: workId,
                starred: starred,
                savedAt: savedAt,
                payload: payload,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$HostWorksTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({hostMediaRefs = false, hostWorkCategoriesRefs = false}) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (hostMediaRefs) db.hostMedia,
                    if (hostWorkCategoriesRefs) db.hostWorkCategories,
                  ],
                  addJoins: null,
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (hostMediaRefs)
                        await $_getPrefetchedData<
                          HostWork,
                          $HostWorksTable,
                          HostMediaData
                        >(
                          currentTable: table,
                          referencedTable: $$HostWorksTableReferences
                              ._hostMediaRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$HostWorksTableReferences(
                                db,
                                table,
                                p0,
                              ).hostMediaRefs,
                          referencedItemsForCurrentItem:
                              (item, referencedItems) => referencedItems.where(
                                (e) => e.workRef == item.ref,
                              ),
                          typedResults: items,
                        ),
                      if (hostWorkCategoriesRefs)
                        await $_getPrefetchedData<
                          HostWork,
                          $HostWorksTable,
                          HostWorkCategory
                        >(
                          currentTable: table,
                          referencedTable: $$HostWorksTableReferences
                              ._hostWorkCategoriesRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$HostWorksTableReferences(
                                db,
                                table,
                                p0,
                              ).hostWorkCategoriesRefs,
                          referencedItemsForCurrentItem:
                              (item, referencedItems) => referencedItems.where(
                                (e) => e.workRef == item.ref,
                              ),
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $$HostWorksTableProcessedTableManager =
    ProcessedTableManager<
      _$HostDatabase,
      $HostWorksTable,
      HostWork,
      $$HostWorksTableFilterComposer,
      $$HostWorksTableOrderingComposer,
      $$HostWorksTableAnnotationComposer,
      $$HostWorksTableCreateCompanionBuilder,
      $$HostWorksTableUpdateCompanionBuilder,
      (HostWork, $$HostWorksTableReferences),
      HostWork,
      PrefetchHooks Function({bool hostMediaRefs, bool hostWorkCategoriesRefs})
    >;
typedef $$HostMediaTableCreateCompanionBuilder =
    HostMediaCompanion Function({
      required String workRef,
      required int position,
      required String payload,
      Value<int> rowid,
    });
typedef $$HostMediaTableUpdateCompanionBuilder =
    HostMediaCompanion Function({
      Value<String> workRef,
      Value<int> position,
      Value<String> payload,
      Value<int> rowid,
    });

final class $$HostMediaTableReferences
    extends BaseReferences<_$HostDatabase, $HostMediaTable, HostMediaData> {
  $$HostMediaTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $HostWorksTable _workRefTable(_$HostDatabase db) =>
      db.hostWorks.createAlias(
        $_aliasNameGenerator(db.hostMedia.workRef, db.hostWorks.ref),
      );

  $$HostWorksTableProcessedTableManager get workRef {
    final $_column = $_itemColumn<String>('work_ref')!;

    final manager = $$HostWorksTableTableManager(
      $_db,
      $_db.hostWorks,
    ).filter((f) => f.ref.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_workRefTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$HostMediaTableFilterComposer
    extends Composer<_$HostDatabase, $HostMediaTable> {
  $$HostMediaTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );

  $$HostWorksTableFilterComposer get workRef {
    final $$HostWorksTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.workRef,
      referencedTable: $db.hostWorks,
      getReferencedColumn: (t) => t.ref,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostWorksTableFilterComposer(
            $db: $db,
            $table: $db.hostWorks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$HostMediaTableOrderingComposer
    extends Composer<_$HostDatabase, $HostMediaTable> {
  $$HostMediaTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );

  $$HostWorksTableOrderingComposer get workRef {
    final $$HostWorksTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.workRef,
      referencedTable: $db.hostWorks,
      getReferencedColumn: (t) => t.ref,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostWorksTableOrderingComposer(
            $db: $db,
            $table: $db.hostWorks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$HostMediaTableAnnotationComposer
    extends Composer<_$HostDatabase, $HostMediaTable> {
  $$HostMediaTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);

  $$HostWorksTableAnnotationComposer get workRef {
    final $$HostWorksTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.workRef,
      referencedTable: $db.hostWorks,
      getReferencedColumn: (t) => t.ref,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostWorksTableAnnotationComposer(
            $db: $db,
            $table: $db.hostWorks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$HostMediaTableTableManager
    extends
        RootTableManager<
          _$HostDatabase,
          $HostMediaTable,
          HostMediaData,
          $$HostMediaTableFilterComposer,
          $$HostMediaTableOrderingComposer,
          $$HostMediaTableAnnotationComposer,
          $$HostMediaTableCreateCompanionBuilder,
          $$HostMediaTableUpdateCompanionBuilder,
          (HostMediaData, $$HostMediaTableReferences),
          HostMediaData,
          PrefetchHooks Function({bool workRef})
        > {
  $$HostMediaTableTableManager(_$HostDatabase db, $HostMediaTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HostMediaTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HostMediaTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HostMediaTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> workRef = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => HostMediaCompanion(
                workRef: workRef,
                position: position,
                payload: payload,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String workRef,
                required int position,
                required String payload,
                Value<int> rowid = const Value.absent(),
              }) => HostMediaCompanion.insert(
                workRef: workRef,
                position: position,
                payload: payload,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$HostMediaTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({workRef = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (workRef) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.workRef,
                                referencedTable: $$HostMediaTableReferences
                                    ._workRefTable(db),
                                referencedColumn: $$HostMediaTableReferences
                                    ._workRefTable(db)
                                    .ref,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$HostMediaTableProcessedTableManager =
    ProcessedTableManager<
      _$HostDatabase,
      $HostMediaTable,
      HostMediaData,
      $$HostMediaTableFilterComposer,
      $$HostMediaTableOrderingComposer,
      $$HostMediaTableAnnotationComposer,
      $$HostMediaTableCreateCompanionBuilder,
      $$HostMediaTableUpdateCompanionBuilder,
      (HostMediaData, $$HostMediaTableReferences),
      HostMediaData,
      PrefetchHooks Function({bool workRef})
    >;
typedef $$HostCategoriesTableCreateCompanionBuilder =
    HostCategoriesCompanion Function({
      required String id,
      required String name,
      Value<int> rowid,
    });
typedef $$HostCategoriesTableUpdateCompanionBuilder =
    HostCategoriesCompanion Function({
      Value<String> id,
      Value<String> name,
      Value<int> rowid,
    });

final class $$HostCategoriesTableReferences
    extends BaseReferences<_$HostDatabase, $HostCategoriesTable, HostCategory> {
  $$HostCategoriesTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static MultiTypedResultKey<$HostWorkCategoriesTable, List<HostWorkCategory>>
  _hostWorkCategoriesRefsTable(_$HostDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.hostWorkCategories,
        aliasName: $_aliasNameGenerator(
          db.hostCategories.id,
          db.hostWorkCategories.categoryId,
        ),
      );

  $$HostWorkCategoriesTableProcessedTableManager get hostWorkCategoriesRefs {
    final manager = $$HostWorkCategoriesTableTableManager(
      $_db,
      $_db.hostWorkCategories,
    ).filter((f) => f.categoryId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(
      _hostWorkCategoriesRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$HostCategoriesTableFilterComposer
    extends Composer<_$HostDatabase, $HostCategoriesTable> {
  $$HostCategoriesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> hostWorkCategoriesRefs(
    Expression<bool> Function($$HostWorkCategoriesTableFilterComposer f) f,
  ) {
    final $$HostWorkCategoriesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.hostWorkCategories,
      getReferencedColumn: (t) => t.categoryId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostWorkCategoriesTableFilterComposer(
            $db: $db,
            $table: $db.hostWorkCategories,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$HostCategoriesTableOrderingComposer
    extends Composer<_$HostDatabase, $HostCategoriesTable> {
  $$HostCategoriesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$HostCategoriesTableAnnotationComposer
    extends Composer<_$HostDatabase, $HostCategoriesTable> {
  $$HostCategoriesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  Expression<T> hostWorkCategoriesRefs<T extends Object>(
    Expression<T> Function($$HostWorkCategoriesTableAnnotationComposer a) f,
  ) {
    final $$HostWorkCategoriesTableAnnotationComposer composer =
        $composerBuilder(
          composer: this,
          getCurrentColumn: (t) => t.id,
          referencedTable: $db.hostWorkCategories,
          getReferencedColumn: (t) => t.categoryId,
          builder:
              (
                joinBuilder, {
                $addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer,
              }) => $$HostWorkCategoriesTableAnnotationComposer(
                $db: $db,
                $table: $db.hostWorkCategories,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer:
                    $removeJoinBuilderFromRootComposer,
              ),
        );
    return f(composer);
  }
}

class $$HostCategoriesTableTableManager
    extends
        RootTableManager<
          _$HostDatabase,
          $HostCategoriesTable,
          HostCategory,
          $$HostCategoriesTableFilterComposer,
          $$HostCategoriesTableOrderingComposer,
          $$HostCategoriesTableAnnotationComposer,
          $$HostCategoriesTableCreateCompanionBuilder,
          $$HostCategoriesTableUpdateCompanionBuilder,
          (HostCategory, $$HostCategoriesTableReferences),
          HostCategory,
          PrefetchHooks Function({bool hostWorkCategoriesRefs})
        > {
  $$HostCategoriesTableTableManager(
    _$HostDatabase db,
    $HostCategoriesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HostCategoriesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HostCategoriesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HostCategoriesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => HostCategoriesCompanion(id: id, name: name, rowid: rowid),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                Value<int> rowid = const Value.absent(),
              }) => HostCategoriesCompanion.insert(
                id: id,
                name: name,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$HostCategoriesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({hostWorkCategoriesRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [
                if (hostWorkCategoriesRefs) db.hostWorkCategories,
              ],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (hostWorkCategoriesRefs)
                    await $_getPrefetchedData<
                      HostCategory,
                      $HostCategoriesTable,
                      HostWorkCategory
                    >(
                      currentTable: table,
                      referencedTable: $$HostCategoriesTableReferences
                          ._hostWorkCategoriesRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$HostCategoriesTableReferences(
                            db,
                            table,
                            p0,
                          ).hostWorkCategoriesRefs,
                      referencedItemsForCurrentItem: (item, referencedItems) =>
                          referencedItems.where((e) => e.categoryId == item.id),
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$HostCategoriesTableProcessedTableManager =
    ProcessedTableManager<
      _$HostDatabase,
      $HostCategoriesTable,
      HostCategory,
      $$HostCategoriesTableFilterComposer,
      $$HostCategoriesTableOrderingComposer,
      $$HostCategoriesTableAnnotationComposer,
      $$HostCategoriesTableCreateCompanionBuilder,
      $$HostCategoriesTableUpdateCompanionBuilder,
      (HostCategory, $$HostCategoriesTableReferences),
      HostCategory,
      PrefetchHooks Function({bool hostWorkCategoriesRefs})
    >;
typedef $$HostWorkCategoriesTableCreateCompanionBuilder =
    HostWorkCategoriesCompanion Function({
      required String workRef,
      required String categoryId,
      Value<int> rowid,
    });
typedef $$HostWorkCategoriesTableUpdateCompanionBuilder =
    HostWorkCategoriesCompanion Function({
      Value<String> workRef,
      Value<String> categoryId,
      Value<int> rowid,
    });

final class $$HostWorkCategoriesTableReferences
    extends
        BaseReferences<
          _$HostDatabase,
          $HostWorkCategoriesTable,
          HostWorkCategory
        > {
  $$HostWorkCategoriesTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static $HostWorksTable _workRefTable(_$HostDatabase db) =>
      db.hostWorks.createAlias(
        $_aliasNameGenerator(db.hostWorkCategories.workRef, db.hostWorks.ref),
      );

  $$HostWorksTableProcessedTableManager get workRef {
    final $_column = $_itemColumn<String>('work_ref')!;

    final manager = $$HostWorksTableTableManager(
      $_db,
      $_db.hostWorks,
    ).filter((f) => f.ref.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_workRefTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static $HostCategoriesTable _categoryIdTable(_$HostDatabase db) =>
      db.hostCategories.createAlias(
        $_aliasNameGenerator(
          db.hostWorkCategories.categoryId,
          db.hostCategories.id,
        ),
      );

  $$HostCategoriesTableProcessedTableManager get categoryId {
    final $_column = $_itemColumn<String>('category_id')!;

    final manager = $$HostCategoriesTableTableManager(
      $_db,
      $_db.hostCategories,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_categoryIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$HostWorkCategoriesTableFilterComposer
    extends Composer<_$HostDatabase, $HostWorkCategoriesTable> {
  $$HostWorkCategoriesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  $$HostWorksTableFilterComposer get workRef {
    final $$HostWorksTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.workRef,
      referencedTable: $db.hostWorks,
      getReferencedColumn: (t) => t.ref,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostWorksTableFilterComposer(
            $db: $db,
            $table: $db.hostWorks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$HostCategoriesTableFilterComposer get categoryId {
    final $$HostCategoriesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.categoryId,
      referencedTable: $db.hostCategories,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostCategoriesTableFilterComposer(
            $db: $db,
            $table: $db.hostCategories,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$HostWorkCategoriesTableOrderingComposer
    extends Composer<_$HostDatabase, $HostWorkCategoriesTable> {
  $$HostWorkCategoriesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  $$HostWorksTableOrderingComposer get workRef {
    final $$HostWorksTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.workRef,
      referencedTable: $db.hostWorks,
      getReferencedColumn: (t) => t.ref,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostWorksTableOrderingComposer(
            $db: $db,
            $table: $db.hostWorks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$HostCategoriesTableOrderingComposer get categoryId {
    final $$HostCategoriesTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.categoryId,
      referencedTable: $db.hostCategories,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostCategoriesTableOrderingComposer(
            $db: $db,
            $table: $db.hostCategories,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$HostWorkCategoriesTableAnnotationComposer
    extends Composer<_$HostDatabase, $HostWorkCategoriesTable> {
  $$HostWorkCategoriesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  $$HostWorksTableAnnotationComposer get workRef {
    final $$HostWorksTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.workRef,
      referencedTable: $db.hostWorks,
      getReferencedColumn: (t) => t.ref,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostWorksTableAnnotationComposer(
            $db: $db,
            $table: $db.hostWorks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$HostCategoriesTableAnnotationComposer get categoryId {
    final $$HostCategoriesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.categoryId,
      referencedTable: $db.hostCategories,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HostCategoriesTableAnnotationComposer(
            $db: $db,
            $table: $db.hostCategories,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$HostWorkCategoriesTableTableManager
    extends
        RootTableManager<
          _$HostDatabase,
          $HostWorkCategoriesTable,
          HostWorkCategory,
          $$HostWorkCategoriesTableFilterComposer,
          $$HostWorkCategoriesTableOrderingComposer,
          $$HostWorkCategoriesTableAnnotationComposer,
          $$HostWorkCategoriesTableCreateCompanionBuilder,
          $$HostWorkCategoriesTableUpdateCompanionBuilder,
          (HostWorkCategory, $$HostWorkCategoriesTableReferences),
          HostWorkCategory,
          PrefetchHooks Function({bool workRef, bool categoryId})
        > {
  $$HostWorkCategoriesTableTableManager(
    _$HostDatabase db,
    $HostWorkCategoriesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HostWorkCategoriesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HostWorkCategoriesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HostWorkCategoriesTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> workRef = const Value.absent(),
                Value<String> categoryId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => HostWorkCategoriesCompanion(
                workRef: workRef,
                categoryId: categoryId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String workRef,
                required String categoryId,
                Value<int> rowid = const Value.absent(),
              }) => HostWorkCategoriesCompanion.insert(
                workRef: workRef,
                categoryId: categoryId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$HostWorkCategoriesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({workRef = false, categoryId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (workRef) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.workRef,
                                referencedTable:
                                    $$HostWorkCategoriesTableReferences
                                        ._workRefTable(db),
                                referencedColumn:
                                    $$HostWorkCategoriesTableReferences
                                        ._workRefTable(db)
                                        .ref,
                              )
                              as T;
                    }
                    if (categoryId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.categoryId,
                                referencedTable:
                                    $$HostWorkCategoriesTableReferences
                                        ._categoryIdTable(db),
                                referencedColumn:
                                    $$HostWorkCategoriesTableReferences
                                        ._categoryIdTable(db)
                                        .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$HostWorkCategoriesTableProcessedTableManager =
    ProcessedTableManager<
      _$HostDatabase,
      $HostWorkCategoriesTable,
      HostWorkCategory,
      $$HostWorkCategoriesTableFilterComposer,
      $$HostWorkCategoriesTableOrderingComposer,
      $$HostWorkCategoriesTableAnnotationComposer,
      $$HostWorkCategoriesTableCreateCompanionBuilder,
      $$HostWorkCategoriesTableUpdateCompanionBuilder,
      (HostWorkCategory, $$HostWorkCategoriesTableReferences),
      HostWorkCategory,
      PrefetchHooks Function({bool workRef, bool categoryId})
    >;
typedef $$HostHistoryTableCreateCompanionBuilder =
    HostHistoryCompanion Function({
      required String scope,
      required String id,
      required int position,
      required String payload,
      Value<int> rowid,
    });
typedef $$HostHistoryTableUpdateCompanionBuilder =
    HostHistoryCompanion Function({
      Value<String> scope,
      Value<String> id,
      Value<int> position,
      Value<String> payload,
      Value<int> rowid,
    });

class $$HostHistoryTableFilterComposer
    extends Composer<_$HostDatabase, $HostHistoryTable> {
  $$HostHistoryTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get scope => $composableBuilder(
    column: $table.scope,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );
}

class $$HostHistoryTableOrderingComposer
    extends Composer<_$HostDatabase, $HostHistoryTable> {
  $$HostHistoryTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get scope => $composableBuilder(
    column: $table.scope,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$HostHistoryTableAnnotationComposer
    extends Composer<_$HostDatabase, $HostHistoryTable> {
  $$HostHistoryTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get scope =>
      $composableBuilder(column: $table.scope, builder: (column) => column);

  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);
}

class $$HostHistoryTableTableManager
    extends
        RootTableManager<
          _$HostDatabase,
          $HostHistoryTable,
          HostHistoryData,
          $$HostHistoryTableFilterComposer,
          $$HostHistoryTableOrderingComposer,
          $$HostHistoryTableAnnotationComposer,
          $$HostHistoryTableCreateCompanionBuilder,
          $$HostHistoryTableUpdateCompanionBuilder,
          (
            HostHistoryData,
            BaseReferences<_$HostDatabase, $HostHistoryTable, HostHistoryData>,
          ),
          HostHistoryData,
          PrefetchHooks Function()
        > {
  $$HostHistoryTableTableManager(_$HostDatabase db, $HostHistoryTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HostHistoryTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HostHistoryTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HostHistoryTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> scope = const Value.absent(),
                Value<String> id = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => HostHistoryCompanion(
                scope: scope,
                id: id,
                position: position,
                payload: payload,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String scope,
                required String id,
                required int position,
                required String payload,
                Value<int> rowid = const Value.absent(),
              }) => HostHistoryCompanion.insert(
                scope: scope,
                id: id,
                position: position,
                payload: payload,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$HostHistoryTableProcessedTableManager =
    ProcessedTableManager<
      _$HostDatabase,
      $HostHistoryTable,
      HostHistoryData,
      $$HostHistoryTableFilterComposer,
      $$HostHistoryTableOrderingComposer,
      $$HostHistoryTableAnnotationComposer,
      $$HostHistoryTableCreateCompanionBuilder,
      $$HostHistoryTableUpdateCompanionBuilder,
      (
        HostHistoryData,
        BaseReferences<_$HostDatabase, $HostHistoryTable, HostHistoryData>,
      ),
      HostHistoryData,
      PrefetchHooks Function()
    >;
typedef $$HostSeenTableCreateCompanionBuilder =
    HostSeenCompanion Function({
      required String ref,
      required String instanceId,
      required bool seen,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$HostSeenTableUpdateCompanionBuilder =
    HostSeenCompanion Function({
      Value<String> ref,
      Value<String> instanceId,
      Value<bool> seen,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

class $$HostSeenTableFilterComposer
    extends Composer<_$HostDatabase, $HostSeenTable> {
  $$HostSeenTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get ref => $composableBuilder(
    column: $table.ref,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get instanceId => $composableBuilder(
    column: $table.instanceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get seen => $composableBuilder(
    column: $table.seen,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$HostSeenTableOrderingComposer
    extends Composer<_$HostDatabase, $HostSeenTable> {
  $$HostSeenTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get ref => $composableBuilder(
    column: $table.ref,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get instanceId => $composableBuilder(
    column: $table.instanceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get seen => $composableBuilder(
    column: $table.seen,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$HostSeenTableAnnotationComposer
    extends Composer<_$HostDatabase, $HostSeenTable> {
  $$HostSeenTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get ref =>
      $composableBuilder(column: $table.ref, builder: (column) => column);

  GeneratedColumn<String> get instanceId => $composableBuilder(
    column: $table.instanceId,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get seen =>
      $composableBuilder(column: $table.seen, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$HostSeenTableTableManager
    extends
        RootTableManager<
          _$HostDatabase,
          $HostSeenTable,
          HostSeenData,
          $$HostSeenTableFilterComposer,
          $$HostSeenTableOrderingComposer,
          $$HostSeenTableAnnotationComposer,
          $$HostSeenTableCreateCompanionBuilder,
          $$HostSeenTableUpdateCompanionBuilder,
          (
            HostSeenData,
            BaseReferences<_$HostDatabase, $HostSeenTable, HostSeenData>,
          ),
          HostSeenData,
          PrefetchHooks Function()
        > {
  $$HostSeenTableTableManager(_$HostDatabase db, $HostSeenTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HostSeenTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HostSeenTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HostSeenTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> ref = const Value.absent(),
                Value<String> instanceId = const Value.absent(),
                Value<bool> seen = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => HostSeenCompanion(
                ref: ref,
                instanceId: instanceId,
                seen: seen,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String ref,
                required String instanceId,
                required bool seen,
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => HostSeenCompanion.insert(
                ref: ref,
                instanceId: instanceId,
                seen: seen,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$HostSeenTableProcessedTableManager =
    ProcessedTableManager<
      _$HostDatabase,
      $HostSeenTable,
      HostSeenData,
      $$HostSeenTableFilterComposer,
      $$HostSeenTableOrderingComposer,
      $$HostSeenTableAnnotationComposer,
      $$HostSeenTableCreateCompanionBuilder,
      $$HostSeenTableUpdateCompanionBuilder,
      (
        HostSeenData,
        BaseReferences<_$HostDatabase, $HostSeenTable, HostSeenData>,
      ),
      HostSeenData,
      PrefetchHooks Function()
    >;
typedef $$HostDownloadsTableCreateCompanionBuilder =
    HostDownloadsCompanion Function({
      required String id,
      required String instanceId,
      required String workId,
      required String payload,
      Value<int> rowid,
    });
typedef $$HostDownloadsTableUpdateCompanionBuilder =
    HostDownloadsCompanion Function({
      Value<String> id,
      Value<String> instanceId,
      Value<String> workId,
      Value<String> payload,
      Value<int> rowid,
    });

class $$HostDownloadsTableFilterComposer
    extends Composer<_$HostDatabase, $HostDownloadsTable> {
  $$HostDownloadsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get instanceId => $composableBuilder(
    column: $table.instanceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get workId => $composableBuilder(
    column: $table.workId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );
}

class $$HostDownloadsTableOrderingComposer
    extends Composer<_$HostDatabase, $HostDownloadsTable> {
  $$HostDownloadsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get instanceId => $composableBuilder(
    column: $table.instanceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get workId => $composableBuilder(
    column: $table.workId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$HostDownloadsTableAnnotationComposer
    extends Composer<_$HostDatabase, $HostDownloadsTable> {
  $$HostDownloadsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get instanceId => $composableBuilder(
    column: $table.instanceId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get workId =>
      $composableBuilder(column: $table.workId, builder: (column) => column);

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);
}

class $$HostDownloadsTableTableManager
    extends
        RootTableManager<
          _$HostDatabase,
          $HostDownloadsTable,
          HostDownload,
          $$HostDownloadsTableFilterComposer,
          $$HostDownloadsTableOrderingComposer,
          $$HostDownloadsTableAnnotationComposer,
          $$HostDownloadsTableCreateCompanionBuilder,
          $$HostDownloadsTableUpdateCompanionBuilder,
          (
            HostDownload,
            BaseReferences<_$HostDatabase, $HostDownloadsTable, HostDownload>,
          ),
          HostDownload,
          PrefetchHooks Function()
        > {
  $$HostDownloadsTableTableManager(_$HostDatabase db, $HostDownloadsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HostDownloadsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HostDownloadsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HostDownloadsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> instanceId = const Value.absent(),
                Value<String> workId = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => HostDownloadsCompanion(
                id: id,
                instanceId: instanceId,
                workId: workId,
                payload: payload,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String instanceId,
                required String workId,
                required String payload,
                Value<int> rowid = const Value.absent(),
              }) => HostDownloadsCompanion.insert(
                id: id,
                instanceId: instanceId,
                workId: workId,
                payload: payload,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$HostDownloadsTableProcessedTableManager =
    ProcessedTableManager<
      _$HostDatabase,
      $HostDownloadsTable,
      HostDownload,
      $$HostDownloadsTableFilterComposer,
      $$HostDownloadsTableOrderingComposer,
      $$HostDownloadsTableAnnotationComposer,
      $$HostDownloadsTableCreateCompanionBuilder,
      $$HostDownloadsTableUpdateCompanionBuilder,
      (
        HostDownload,
        BaseReferences<_$HostDatabase, $HostDownloadsTable, HostDownload>,
      ),
      HostDownload,
      PrefetchHooks Function()
    >;

class $HostDatabaseManager {
  final _$HostDatabase _db;
  $HostDatabaseManager(this._db);
  $$HostDocumentsTableTableManager get hostDocuments =>
      $$HostDocumentsTableTableManager(_db, _db.hostDocuments);
  $$HostCreatorsTableTableManager get hostCreators =>
      $$HostCreatorsTableTableManager(_db, _db.hostCreators);
  $$HostAccountsTableTableManager get hostAccounts =>
      $$HostAccountsTableTableManager(_db, _db.hostAccounts);
  $$HostCreatorAccountsTableTableManager get hostCreatorAccounts =>
      $$HostCreatorAccountsTableTableManager(_db, _db.hostCreatorAccounts);
  $$HostWorksTableTableManager get hostWorks =>
      $$HostWorksTableTableManager(_db, _db.hostWorks);
  $$HostMediaTableTableManager get hostMedia =>
      $$HostMediaTableTableManager(_db, _db.hostMedia);
  $$HostCategoriesTableTableManager get hostCategories =>
      $$HostCategoriesTableTableManager(_db, _db.hostCategories);
  $$HostWorkCategoriesTableTableManager get hostWorkCategories =>
      $$HostWorkCategoriesTableTableManager(_db, _db.hostWorkCategories);
  $$HostHistoryTableTableManager get hostHistory =>
      $$HostHistoryTableTableManager(_db, _db.hostHistory);
  $$HostSeenTableTableManager get hostSeen =>
      $$HostSeenTableTableManager(_db, _db.hostSeen);
  $$HostDownloadsTableTableManager get hostDownloads =>
      $$HostDownloadsTableTableManager(_db, _db.hostDownloads);
}
