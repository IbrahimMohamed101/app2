import 'dart:convert';
import 'dart:io';

import 'package:basic_diet/data/mappers/current_subscription_overview_mapper.dart';
import 'package:basic_diet/data/request/pickup_request_request.dart';
import 'package:basic_diet/data/response/current_subscription_overview_response.dart';
import 'package:basic_diet/domain/model/subscription_pickup_request_model.dart';
import 'package:basic_diet/domain/model/subscription_day_model.dart';
import 'package:basic_diet/domain/model/timeline_model.dart';
import 'package:basic_diet/domain/repository/repository.dart';
import 'package:basic_diet/domain/usecase/create_pickup_request_usecase.dart';
import 'package:basic_diet/domain/usecase/get_pickup_request_status_usecase.dart';
import 'package:basic_diet/data/network/failure.dart';
import 'package:basic_diet/presentation/main/cart/bloc/cart_event.dart';
import 'package:basic_diet/presentation/main/cart/bloc/cart_state.dart';
import 'package:basic_diet/presentation/main/cart/checkout_screen.dart';
import 'package:basic_diet/presentation/resources/strings_manager.dart';
import 'package:basic_diet/presentation/plans/widgets/fulfillment/multi_request_pickup_section.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('pickup multi-request contract', () {
    test('parses overview multi_request fields and latestPickupRequest', () {
      final response = CurrentSubscriptionOverviewResponse.fromJson({
        'status': true,
        'data': {
          '_id': 'sub-1',
          'businessDate': '2026-05-18',
          'deliveryMode': 'pickup',
          'pickupPreparation': {
            'flowStatus': 'available',
            'mode': 'multi_request',
            'canCreatePickupRequest': true,
            'availableMealBalance': 6,
            'activePickupRequestCount': 1,
            'latestPickupRequest': {
              'requestId': 'req-1',
              'entityId': 'req-1',
              'subscriptionId': 'sub-1',
              'subscriptionDayId': 'day-1',
              'date': '2026-05-18',
              'mealCount': 2,
              'currentStep': 3,
              'status': 'in_preparation',
              'statusLabel': 'Kitchen is preparing your meals',
              'message': 'Chef is hand-picking ingredients.',
              'isReady': false,
              'isCompleted': false,
              'createdAt': '2026-05-18T09:00:00.000Z',
            },
          },
        },
      });

      final overview = response.toDomain().data!;
      final prep = overview.pickupPreparation!;

      expect(prep.isMultiRequest, isTrue);
      expect(prep.canCreateAvailableMultiRequest, isTrue);
      expect(prep.availableMealBalance, 6);
      expect(prep.activePickupRequestCount, 1);
      expect(prep.latestPickupRequest?.requestId, 'req-1');
      expect(prep.latestPickupRequest?.entityId, 'req-1');
      expect(prep.latestPickupRequest?.mealCount, 2);
    });

    test('omitted mode remains legacy compatible', () {
      final response = CurrentSubscriptionOverviewResponse.fromJson({
        'status': true,
        'data': {
          '_id': 'sub-1',
          'deliveryMode': 'pickup',
          'pickupPreparation': {
            'flowStatus': 'available',
            'canRequestPrepare': true,
          },
        },
      });

      final prep = response.toDomain().data!.pickupPreparation!;

      expect(prep.isMultiRequest, isFalse);
      expect(prep.canRequestPrepare, isTrue);
      expect(prep.canCreateAvailableMultiRequest, isFalse);
    });

    test('create pickup request body sends idempotencyKey', () {
      const request = PickupRequestRequest(
        date: '2026-05-18',
        mealCount: 2,
        idempotencyKey: 'submit-key',
      );

      expect(request.toJson(), {
        'date': '2026-05-18',
        'mealCount': 2,
        'idempotencyKey': 'submit-key',
      });
    });

    test('createPickupRequest use case forwards idempotencyKey', () async {
      final repository = _FakePickupRepository();
      final useCase = CreatePickupRequestUseCase(repository);

      await useCase.execute(
        const CreatePickupRequestInput(
          subscriptionId: 'sub-1',
          date: '2026-05-18',
          mealCount: 3,
          idempotencyKey: 'submit-key',
        ),
      );

      expect(repository.createdSubscriptionId, 'sub-1');
      expect(repository.createdDate, '2026-05-18');
      expect(repository.createdMealCount, 3);
      expect(repository.createdIdempotencyKey, 'submit-key');
    });

    test(
      'request status use case uses requestId in multi_request polling',
      () async {
        final repository = _FakePickupRepository();
        final useCase = GetPickupRequestStatusUseCase(repository);

        await useCase.execute(
          const GetPickupRequestStatusInput(
            subscriptionId: 'sub-1',
            requestId: 'req-1',
          ),
        );

        expect(repository.statusSubscriptionId, 'sub-1');
        expect(repository.statusRequestId, 'req-1');
      },
    );

    test('pickupCode is hidden before ready_for_pickup', () {
      const request = SubscriptionPickupRequestModel(
        status: 'in_preparation',
        pickupCode: '123456',
      );

      expect(request.canShowPickupCode, isFalse);
    });

    test('pickupCode is visible when ready or fulfilled', () {
      const ready = SubscriptionPickupRequestModel(
        status: 'ready_for_pickup',
        pickupCode: '123456',
      );
      const fulfilled = SubscriptionPickupRequestModel(
        status: 'fulfilled',
        pickupCode: '123456',
      );

      expect(ready.canShowPickupCode, isTrue);
      expect(fulfilled.canShowPickupCode, isTrue);
    });

    test('polling continues for active request statuses', () {
      expect(
        const SubscriptionPickupRequestModel(status: 'locked').shouldPoll,
        isTrue,
      );
      expect(
        const SubscriptionPickupRequestModel(
          status: 'in_preparation',
        ).shouldPoll,
        isTrue,
      );
      expect(
        const SubscriptionPickupRequestModel(
          status: 'ready_for_pickup',
        ).shouldPoll,
        isTrue,
      );

      for (final status in ['fulfilled', 'no_show', 'canceled']) {
        expect(
          SubscriptionPickupRequestModel(status: status).shouldPoll,
          isFalse,
        );
      }
    });

    test('all final backend statuses parse as non-polling statuses', () {
      for (final status in ['fulfilled', 'no_show', 'canceled']) {
        final response = SubscriptionPickupRequestModel(status: status);
        expect(response.shouldPoll, isFalse);
      }
    });

    test('active request statuses map to in-card UI text keys', () {
      expect(
        pickupRequestUiData('locked').title,
        'pickupRequestWaitingKitchen',
      );
      expect(
        pickupRequestUiData('locked').message,
        'pickupRequestLockedMessage',
      );
      expect(
        pickupRequestUiData('in_preparation').title,
        'pickupRequestKitchenPreparing',
      );
      expect(
        pickupRequestUiData('ready_for_pickup').message,
        'pickupRequestReadyMessage',
      );
    });

    test('terminal statuses map to in-card UI text keys', () {
      expect(pickupRequestUiData('fulfilled').title, 'pickupRequestFulfilled');
      expect(
        pickupRequestUiData('no_show').message,
        'pickupRequestNoShowMessage',
      );
      expect(
        pickupRequestUiData('canceled').message,
        'pickupRequestCanceledMessage',
      );
    });

    test('pickup request date formatter hides raw ISO strings', () {
      final formatted = formatPickupRequestDate(
        '2026-05-13T01:18:02.791Z',
        now: DateTime(2026, 5, 13, 4, 30),
      );

      expect(formatted, startsWith('اليوم '));
      expect(formatted, isNot(contains('T')));
      expect(formatted, isNot(contains('Z')));
    });

    test('meal count uses selectedTotalMealCount first', () {
      final day = _timelineDay(
        planning: PlanningModel(selectedTotalMealCount: 3),
        plannerMeta: _plannerMeta(completeSlotCount: 2),
        selectedMeals: 1,
      );

      expect(calculateMultiRequestMealCount(day), 3);
    });

    test('meal count falls back to complete slots then slot length', () {
      final completeSlotsDay = _timelineDay(
        mealSlots: const [
          TimelineMealSlot(slotIndex: 0, status: 'complete'),
          TimelineMealSlot(slotIndex: 1, status: 'empty'),
        ],
      );
      final baseSlotsDay = _timelineDay(
        mealSlots: const [
          TimelineMealSlot(slotIndex: 0),
          TimelineMealSlot(slotIndex: 1),
        ],
      );

      expect(calculateMultiRequestMealCount(completeSlotsDay), 1);
      expect(calculateMultiRequestMealCount(baseSlotsDay), 2);
    });

    test('meal count falls back to selectedMeals', () {
      final day = _timelineDay(selectedMeals: 4);

      expect(calculateMultiRequestMealCount(day), 4);
    });

    test('fulfilled latest request does not disable a new allowed request', () {
      final response = CurrentSubscriptionOverviewResponse.fromJson({
        'status': true,
        'data': {
          '_id': 'sub-1',
          'deliveryMode': 'pickup',
          'pickupPreparation': {
            'flowStatus': 'available',
            'mode': 'multi_request',
            'canCreatePickupRequest': true,
            'availableMealBalance': 1,
            'latestPickupRequest': {
              'requestId': 'req-1',
              'status': 'fulfilled',
              'pickupCode': '123456',
            },
          },
        },
      });

      final prep = response.toDomain().data!.pickupPreparation!;

      expect(prep.latestPickupRequest?.status, 'fulfilled');
      expect(prep.canCreateAvailableMultiRequest, isTrue);
    });

    test('button condition is disabled without balance or permission', () {
      final noBalance =
          CurrentSubscriptionOverviewResponse.fromJson({
            'status': true,
            'data': {
              'pickupPreparation': {
                'flowStatus': 'available',
                'mode': 'multi_request',
                'canCreatePickupRequest': true,
                'availableMealBalance': 0,
              },
            },
          }).toDomain().data!.pickupPreparation!;

      final noPermission =
          CurrentSubscriptionOverviewResponse.fromJson({
            'status': true,
            'data': {
              'pickupPreparation': {
                'flowStatus': 'available',
                'mode': 'multi_request',
                'canCreatePickupRequest': false,
                'availableMealBalance': 3,
              },
            },
          }).toDomain().data!.pickupPreparation!;

      expect(noBalance.canCreateAvailableMultiRequest, isFalse);
      expect(noPermission.canCreateAvailableMultiRequest, isFalse);
    });

    test('closed restaurant disables pickup create button contract', () {
      final overview =
          CurrentSubscriptionOverviewResponse.fromJson({
            'status': true,
            'data': {
              '_id': 'sub-1',
              'deliveryMode': 'pickup',
              'pickupPreparation': {
                'flowStatus': 'available',
                'mode': 'multi_request',
                'canCreatePickupRequest': true,
                'availableMealBalance': 3,
                'restaurantHours': {
                  'isOpenNow': false,
                  'openTime': '10:00',
                  'closeTime': '23:00',
                },
              },
            },
          }).toDomain().data!;

      expect(isRestaurantClosedForPickupCreation(overview), isTrue);
      expect(
        overview.pickupPreparation!.canCreateAvailableMultiRequest,
        isFalse,
      );
    });

    test('closed restaurant shows working hours', () {
      final overview =
          CurrentSubscriptionOverviewResponse.fromJson({
            'status': true,
            'data': {
              'pickupPreparation': {
                'flowStatus': 'available',
                'mode': 'multi_request',
                'canCreatePickupRequest': true,
                'availableMealBalance': 3,
                'restaurantHours': {
                  'isOpenNow': false,
                  'openTime': '10:00',
                  'closeTime': '23:00',
                },
              },
            },
          }).toDomain().data!;

      expect(pickupWorkingHoursSummary(overview), '10:00 ص - 11:00 م');
    });

    test('active request remains visible even if restaurant is closed', () {
      final overview =
          CurrentSubscriptionOverviewResponse.fromJson({
            'status': true,
            'data': {
              '_id': 'sub-1',
              'deliveryMode': 'pickup',
              'pickupPreparation': {
                'flowStatus': 'available',
                'mode': 'multi_request',
                'canCreatePickupRequest': false,
                'availableMealBalance': 3,
                'reason': 'RESTAURANT_CLOSED',
                'restaurantHours': {'isOpenNow': false},
                'latestPickupRequest': {
                  'requestId': 'req-1',
                  'status': 'ready_for_pickup',
                  'pickupCode': '123456',
                },
              },
            },
          }).toDomain().data!;

      final request = overview.pickupPreparation!.latestPickupRequest!;
      expect(isRestaurantClosedForPickupCreation(overview), isTrue);
      expect(request.status, 'ready_for_pickup');
      expect(request.shouldPoll, isTrue);
      expect(request.canShowPickupCode, isTrue);
    });

    test('RESTAURANT_CLOSED error displays localized message key', () {
      final arTranslations =
          jsonDecode(File('assets/translations/ar-SA.json').readAsStringSync())
              as Map<String, dynamic>;

      expect(
        checkoutErrorMessageKey('RESTAURANT_CLOSED', null),
        Strings.restaurantClosedOrderMessage,
      );
      expect(
        arTranslations[Strings.restaurantClosedOrderMessage],
        'المطعم مغلق حاليًا. يمكنك الطلب خلال ساعات العمل.',
      );
    });

    test(
      'one-time order button is disabled when selected restaurant is closed',
      () {
        const cart = CartLoaded(
          selectedBranchId: 'main',
          selectedPickupWindow: '18:00-20:00',
          restaurantHours: {
            'main': {
              'isOpenNow': false,
              'openTime': '10:00',
              'closeTime': '23:00',
              'blockingReason': 'RESTAURANT_CLOSED',
            },
          },
          items: [CartItem(productId: 'meal-1', name: 'Meal', qty: 1)],
        );

        expect(cart.isSelectedRestaurantClosed, isTrue);
        expect(cart.selectedWorkingHoursSummary, '10:00 ص - 11:00 م');
        expect(cart.canCheckout, isFalse);
      },
    );
  });
}

PlannerMetaModel _plannerMeta({required int completeSlotCount}) {
  return PlannerMetaModel(
    requiredSlotCount: completeSlotCount,
    emptySlotCount: 0,
    partialSlotCount: 0,
    completeSlotCount: completeSlotCount,
    premiumSlotCount: 0,
    premiumPendingPaymentCount: 0,
    premiumTotalHalala: 0,
    isDraftValid: true,
    isConfirmable: true,
  );
}

TimelineDayModel _timelineDay({
  PlanningModel? planning,
  PlannerMetaModel? plannerMeta,
  List<TimelineMealSlot> mealSlots = const [],
  int selectedMeals = 0,
}) {
  return TimelineDayModel(
    date: '2026-05-18',
    day: 'Mon',
    month: 'May',
    dayNumber: 18,
    status: 'open',
    canBePrepared: true,
    fulfillmentReady: false,
    consumptionState: 'consumable_today',
    selectedMeals: selectedMeals,
    requiredMeals: 0,
    selections: const [],
    premiumSelections: const [],
    mealSlots: mealSlots,
    plannerMeta: plannerMeta,
    planning: planning,
  );
}

class _FakePickupRepository implements Repository {
  String? createdSubscriptionId;
  String? createdDate;
  int? createdMealCount;
  String? createdIdempotencyKey;
  String? statusSubscriptionId;
  String? statusRequestId;

  @override
  Future<Either<Failure, SubscriptionPickupRequestModel>> createPickupRequest({
    required String subscriptionId,
    required String date,
    required int mealCount,
    String? idempotencyKey,
  }) async {
    createdSubscriptionId = subscriptionId;
    createdDate = date;
    createdMealCount = mealCount;
    createdIdempotencyKey = idempotencyKey;
    return const Right(SubscriptionPickupRequestModel(requestId: 'req-1'));
  }

  @override
  Future<Either<Failure, SubscriptionPickupRequestModel>>
  getPickupRequestStatus({
    required String subscriptionId,
    required String requestId,
  }) async {
    statusSubscriptionId = subscriptionId;
    statusRequestId = requestId;
    return Right(SubscriptionPickupRequestModel(requestId: requestId));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
