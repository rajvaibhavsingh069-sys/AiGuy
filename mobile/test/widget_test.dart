import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mobile/main.dart';

void main() {
  testWidgets('Neuron RAG home screen renders', (WidgetTester tester) async {
    await tester.pumpWidget(const NeuronRagApp());

    expect(find.text('Neuron RAG'), findsOneWidget);
    expect(find.text('What can I ask?'), findsOneWidget);
    expect(find.text('How It Worked'), findsOneWidget);

    await tester.enterText(
      find.byType(EditableText),
      'What do people say about delivery?',
    );

    expect(find.text('What do people say about delivery?'), findsOneWidget);
  });
}
