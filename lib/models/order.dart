import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/constants/app_constants.dart';

class PosOrder {
  const PosOrder({
    required this.id,
    required this.tableId,
    required this.tableName,
    required this.status,
    required this.kitchenStatus,
    required this.paymentStatus,
    required this.total,
    required this.paidTotal,
    required this.pendingTotal,
    required this.personNames,
    required this.orderType,
    this.platformId,
    this.platformName,
    this.takeoutNumber,
    this.customerName,
    this.isTableGroup = false,
    this.primaryTableId,
    this.primaryTableName,
    this.tableIds = const [],
    this.tableNames = const [],
    this.tableGroupLabel,
    this.createdAt,
    this.updatedAt,
    this.captureRevision = 0,
    this.pendingCaptureCount = 0,
    this.sentToKitchenAt,
    this.paidAt,
    this.cancelledAt,
    this.canceledAt,
    this.closedAt,
    this.cancelledByEmployeeId,
    this.cancelledByEmployeeName,
    this.cancelReason,
    this.explicitDiscount = 0,
    this.explicitDiscountFields = const {},
    this.discountApplied = false,
    this.discountSource,
    this.discountCatalogId,
    this.discountType,
    this.discountName,
    this.discountConcept,
    this.discountPercent,
    this.discountRate,
    this.discountReason,
    this.discountBeneficiaryEmployeeId,
    this.discountBeneficiaryEmployeeName,
    this.discountBeneficiaryPartnerId,
    this.discountBeneficiaryPartnerName,
    this.discountBeneficiaryName,
    this.employeeConsumptionName,
    this.beneficiaryEmployeeName,
    this.partnerName,
    this.familyBeneficiaryName,
    this.discountAuthorizedByEmployeeId,
    this.discountAuthorizedByEmployeeName,
    this.discountAppliedByEmployeeId,
    this.discountAppliedByEmployeeName,
    this.discountAppliedAt,
    this.grossSubtotal,
    this.netTotal,
    this.businessDate,
    this.operationalDate,
    this.cashSessionId,
    this.saleFolioSequence,
    this.saleFolioDisplay,
    this.saleFolioFull,
    this.saleFolioBusinessDate,
    this.saleFolioBranchId,
    this.saleFolioRestaurantId,
    this.saleFolioAssignedAt,
    this.saleFolioVersion,
    this.visitClassification,
    this.isFirstVisit,
    this.visitSurveyAnsweredAt,
    this.visitSurveyAnsweredBy,
    this.visitSurveyVersion,
    this.restaurantId = AppConstants.restaurantId,
    this.restaurantName = AppConstants.restaurantName,
    this.branchId = AppConstants.defaultBranchId,
    this.branchName = AppConstants.defaultBranchName,
  });

  final String id;
  final String tableId;
  final String tableName;
  final String status;
  final String kitchenStatus;
  final String paymentStatus;
  final double total;
  final double paidTotal;
  final double pendingTotal;
  final Map<int, String> personNames;
  final String orderType;
  final String? platformId;
  final String? platformName;
  final int? takeoutNumber;
  final String? customerName;
  final bool isTableGroup;
  final String? primaryTableId;
  final String? primaryTableName;
  final List<String> tableIds;
  final List<String> tableNames;
  final String? tableGroupLabel;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final int captureRevision;
  final int pendingCaptureCount;
  final DateTime? sentToKitchenAt;
  final DateTime? paidAt;
  final DateTime? cancelledAt;
  final DateTime? canceledAt;
  final DateTime? closedAt;
  final String? cancelledByEmployeeId;
  final String? cancelledByEmployeeName;
  final String? cancelReason;
  final double explicitDiscount;
  final Map<String, double> explicitDiscountFields;
  final bool discountApplied;
  final String? discountSource;
  final String? discountCatalogId;
  final String? discountType;
  final String? discountName;
  final String? discountConcept;
  final double? discountPercent;
  final double? discountRate;
  final String? discountReason;
  final String? discountBeneficiaryEmployeeId;
  final String? discountBeneficiaryEmployeeName;
  final String? discountBeneficiaryPartnerId;
  final String? discountBeneficiaryPartnerName;
  final String? discountBeneficiaryName;
  final String? employeeConsumptionName;
  final String? beneficiaryEmployeeName;
  final String? partnerName;
  final String? familyBeneficiaryName;
  final String? discountAuthorizedByEmployeeId;
  final String? discountAuthorizedByEmployeeName;
  final String? discountAppliedByEmployeeId;
  final String? discountAppliedByEmployeeName;
  final DateTime? discountAppliedAt;
  final double? grossSubtotal;
  final double? netTotal;
  final String? businessDate;
  final String? operationalDate;
  final String? cashSessionId;
  final int? saleFolioSequence;
  final String? saleFolioDisplay;
  final String? saleFolioFull;
  final String? saleFolioBusinessDate;
  final String? saleFolioBranchId;
  final String? saleFolioRestaurantId;
  final DateTime? saleFolioAssignedAt;
  final int? saleFolioVersion;
  final String? visitClassification;
  final bool? isFirstVisit;
  final DateTime? visitSurveyAnsweredAt;
  final String? visitSurveyAnsweredBy;
  final int? visitSurveyVersion;
  final String restaurantId;
  final String restaurantName;
  final String branchId;
  final String branchName;

  factory PosOrder.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? {};

    return PosOrder(
      id: doc.id,
      tableId: data['tableId'] as String? ?? '',
      tableName: data['tableName'] as String? ?? 'Mesa',
      status: data['status'] as String? ?? 'open',
      kitchenStatus: data['kitchenStatus'] as String? ?? 'pending',
      paymentStatus: data['paymentStatus'] as String? ?? 'pending',
      total: (data['total'] as num?)?.toDouble() ?? 0,
      paidTotal: (data['paidTotal'] as num?)?.toDouble() ?? 0,
      pendingTotal: (data['pendingTotal'] as num?)?.toDouble() ?? 0,
      personNames: _readPersonNames(data['personNames']),
      orderType: data['orderType'] as String? ?? 'dine_in',
      platformId: data['platformId'] as String?,
      platformName: data['platformName'] as String?,
      takeoutNumber: (data['takeoutNumber'] as num?)?.toInt(),
      customerName: data['customerName'] as String?,
      isTableGroup: data['isTableGroup'] as bool? ?? false,
      primaryTableId: data['primaryTableId'] as String?,
      primaryTableName: data['primaryTableName'] as String?,
      tableIds: _readStringList(data['tableIds']),
      tableNames: _readStringList(data['tableNames']),
      tableGroupLabel: _readOptionalString(data['tableGroupLabel']),
      createdAt: _toDate(data['createdAt']),
      updatedAt: _toDate(data['updatedAt']),
      captureRevision: (data['captureRevision'] as num?)?.toInt() ?? 0,
      // Missing is the legacy-document default. Present but malformed data
      // fails closed so a corrupt counter cannot silently enable checkout.
      pendingCaptureCount: _pendingCaptureCount(data['pendingCaptureCount']),
      sentToKitchenAt: _toDate(data['sentToKitchenAt']),
      paidAt: _toDate(data['paidAt']),
      cancelledAt: _toDate(data['cancelledAt']),
      canceledAt: _toDate(data['canceledAt']),
      closedAt: _toDate(data['closedAt']),
      cancelledByEmployeeId: data['cancelledByEmployeeId'] as String?,
      cancelledByEmployeeName: data['cancelledByEmployeeName'] as String?,
      cancelReason: data['cancelReason'] as String?,
      explicitDiscount: _readExplicitDiscount(data),
      explicitDiscountFields: _readExplicitDiscountFields(data),
      discountApplied: data['discountApplied'] as bool? ?? false,
      discountSource: _readOptionalString(data['discountSource']),
      discountCatalogId: _readOptionalString(data['discountCatalogId']),
      discountType:
          _readOptionalString(data['discountType']) ??
          _readOptionalString(data['lastAppliedDiscountType']),
      discountName:
          _readOptionalString(data['discountName']) ??
          _readOptionalString(data['lastAppliedDiscountName']),
      discountConcept:
          _readOptionalString(data['discountConcept']) ??
          _readOptionalString(data['discountName']),
      discountPercent: _readOptionalDouble(
        data['discountPercent'] ?? data['discountPercentage'],
      ),
      discountRate: _readOptionalDouble(data['discountRate']),
      discountReason:
          _readOptionalString(data['discountReason']) ??
          _readOptionalString(data['lastDiscountReason']),
      discountBeneficiaryEmployeeId: _readOptionalString(
        data['discountBeneficiaryEmployeeId'],
      ),
      discountBeneficiaryEmployeeName: _readOptionalString(
        data['discountBeneficiaryEmployeeName'],
      ),
      discountBeneficiaryPartnerId: _readOptionalString(
        data['discountBeneficiaryPartnerId'] ??
            data['discountAuthorizedByPartnerId'],
      ),
      discountBeneficiaryPartnerName: _readOptionalString(
        data['discountBeneficiaryPartnerName'] ??
            data['discountAuthorizedByPartnerName'],
      ),
      discountBeneficiaryName: _readOptionalString(
        data['discountBeneficiaryName'],
      ),
      employeeConsumptionName: _readOptionalString(
        data['employeeConsumptionName'],
      ),
      beneficiaryEmployeeName: _readOptionalString(
        data['beneficiaryEmployeeName'],
      ),
      partnerName: _readOptionalString(data['partnerName']),
      familyBeneficiaryName: _readOptionalString(data['familyBeneficiaryName']),
      discountAuthorizedByEmployeeId: _readOptionalString(
        data['discountAuthorizedByEmployeeId'],
      ),
      discountAuthorizedByEmployeeName: _readOptionalString(
        data['discountAuthorizedByEmployeeName'],
      ),
      discountAppliedByEmployeeId: _readOptionalString(
        data['discountAppliedByEmployeeId'],
      ),
      discountAppliedByEmployeeName: _readOptionalString(
        data['discountAppliedByEmployeeName'],
      ),
      discountAppliedAt: _toDate(data['discountAppliedAt']),
      grossSubtotal: _readOptionalDouble(data['grossSubtotal']),
      netTotal: _readOptionalDouble(data['netTotal']),
      businessDate: _readOptionalString(data['businessDate']),
      operationalDate: _readOptionalString(data['operationalDate']),
      cashSessionId: _readOptionalString(data['cashSessionId']),
      saleFolioSequence: (data['saleFolioSequence'] as num?)?.toInt(),
      saleFolioDisplay: _readOptionalString(data['saleFolioDisplay']),
      saleFolioFull: _readOptionalString(data['saleFolioFull']),
      saleFolioBusinessDate: _readOptionalString(data['saleFolioBusinessDate']),
      saleFolioBranchId: _readOptionalString(data['saleFolioBranchId']),
      saleFolioRestaurantId: _readOptionalString(data['saleFolioRestaurantId']),
      saleFolioAssignedAt: _toDate(data['saleFolioAssignedAt']),
      saleFolioVersion: (data['saleFolioVersion'] as num?)?.toInt(),
      visitClassification: _readOptionalString(data['visitClassification']),
      isFirstVisit: data['isFirstVisit'] as bool?,
      visitSurveyAnsweredAt: _toDate(data['visitSurveyAnsweredAt']),
      visitSurveyAnsweredBy: _readOptionalString(data['visitSurveyAnsweredBy']),
      visitSurveyVersion: (data['visitSurveyVersion'] as num?)?.toInt(),
      restaurantId:
          data['restaurantId'] as String? ?? AppConstants.restaurantId,
      restaurantName:
          data['restaurantName'] as String? ?? AppConstants.restaurantName,
      branchId: data['branchId'] as String? ?? AppConstants.defaultBranchId,
      branchName:
          data['branchName'] as String? ?? AppConstants.defaultBranchName,
    );
  }

  String personName(int personNumber) {
    final custom = personNames[personNumber]?.trim();
    if (custom != null && custom.isNotEmpty) {
      return custom;
    }
    return 'Persona $personNumber';
  }

  String get displayName {
    if (orderType == 'standing') {
      final name = customerName?.trim();
      return 'Sin mesa · ${name == null || name.isEmpty ? 'Sin nombre' : name}';
    }
    if (orderType == 'takeout') {
      final platform = platformName?.trim();
      final number = takeoutNumber == null ? '' : ' · #$takeoutNumber';
      if (platform != null && platform.isNotEmpty) {
        return 'Para llevar · $platform$number';
      }
      return 'Para llevar$number';
    }
    final groupLabel = tableGroupLabel?.trim();
    return groupLabel == null || groupLabel.isEmpty ? tableName : groupLabel;
  }

  String get customerDisplayName {
    final clean = customerName?.trim();
    return clean == null || clean.isEmpty ? 'Sin nombre' : clean;
  }

  String get orderTypeLabel {
    return switch (orderType) {
      'takeout' => 'Para llevar',
      'standing' => 'Parados sin mesa',
      'dine_in' || 'table' => 'En mesa',
      _ => orderType,
    };
  }

  List<String> get linkedTableIds {
    if (tableIds.isNotEmpty) return tableIds;
    if (orderType == 'dine_in' && tableId.trim().isNotEmpty) return [tableId];
    return const [];
  }

  String get visitClassificationStatus {
    final clean = visitClassification?.trim().toLowerCase();
    if (clean == 'first_time') return 'first_time';
    if (clean == 'returning') return 'returning';
    if (isFirstVisit == true) return 'first_time';
    if (isFirstVisit == false) return 'returning';
    return 'unknown';
  }

  String get visitClassificationLabel {
    return switch (visitClassificationStatus) {
      'first_time' => 'Primera visita',
      'returning' => 'Recurrente',
      _ => 'Sin clasificar',
    };
  }

  static Map<int, String> _readPersonNames(Object? value) {
    if (value is! Map) {
      return const {};
    }

    final names = <int, String>{};
    for (final entry in value.entries) {
      final key = int.tryParse(entry.key.toString());
      final name = entry.value?.toString().trim();
      if (key != null && name != null && name.isNotEmpty) {
        names[key] = name;
      }
    }
    return names;
  }

  static List<String> _readStringList(Object? value) {
    if (value is! List) return const [];
    return value
        .map((entry) => entry.toString().trim())
        .where((entry) => entry.isNotEmpty)
        .toList(growable: false);
  }

  static DateTime? _toDate(Object? value) {
    if (value is Timestamp) {
      return value.toDate();
    }

    return null;
  }

  static double _readExplicitDiscount(Map<String, dynamic> data) {
    final fields = _readExplicitDiscountFields(data);
    for (final key in const [
      'totalDiscountAmount',
      'totalDiscount',
      'discountTotal',
      'discountAmount',
      'appliedDiscount',
      'discount',
      'employeeDiscount',
      'partnerDiscount',
      'familyDiscount',
      'courtesyAmount',
      'complimentaryAmount',
      'promotionDiscount',
      'promoDiscount',
      'employeeConsumptionDiscount',
      'benefitAmount',
    ]) {
      final value = fields[key];
      if (value != null && value > 0) return value;
    }
    return 0;
  }

  static Map<String, double> _readExplicitDiscountFields(
    Map<String, dynamic> data,
  ) {
    final fields = <String, double>{};
    for (final key in const [
      'discount',
      'discountAmount',
      'totalDiscount',
      'discountTotal',
      'appliedDiscount',
      'employeeDiscount',
      'partnerDiscount',
      'familyDiscount',
      'percentageDiscount',
      'discountPercent',
      'discountPercentage',
      'appliedDiscountPercent',
      'promotionDiscount',
      'promoDiscount',
      'complimentaryAmount',
      'courtesyAmount',
      'employeeConsumptionDiscount',
      'netDiscount',
      'totalDiscountAmount',
      'benefitAmount',
    ]) {
      final value = _toDouble(data[key]);
      if (value > 0) fields[key] = value;
    }
    return fields;
  }

  static double _toDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) {
      return double.tryParse(value.trim().replaceAll(',', '')) ?? 0;
    }
    return 0;
  }

  static String? _readOptionalString(Object? value) {
    final clean = value?.toString().trim();
    return clean == null || clean.isEmpty ? null : clean;
  }

  static double? _readOptionalDouble(Object? value) {
    final parsed = _toDouble(value);
    return parsed == 0 ? null : parsed;
  }
}

int _pendingCaptureCount(Object? value) {
  if (value == null) return 0;
  if (value is num &&
      value.isFinite &&
      value >= 0 &&
      value == value.roundToDouble()) {
    return value.toInt();
  }
  return 1;
}
