import 'package:basic_diet/domain/model/subscription_pickup_request_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pickup request model exposes terminal status safely', () {
    const request = SubscriptionPickupRequestModel(status: 'fulfilled');

    expect(request.shouldPoll, isFalse);
    expect(request.isMultiRequestActive, isFalse);
  });

  test('ready pickup request keeps polling until terminal status', () {
    const request = SubscriptionPickupRequestModel(status: 'ready_for_pickup');

    expect(request.shouldPoll, isTrue);
    expect(request.isMultiRequestActive, isTrue);
  });
}
