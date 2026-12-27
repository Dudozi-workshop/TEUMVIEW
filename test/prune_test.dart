import 'package:flutter_test/flutter_test.dart';
import 'package:teumview/layout.dart';
import 'package:teumview/panel_rules.dart';
void main(){
 test('picker restored kinds offered, plumbing hidden',(){
  expect(pickerWidgetKinds.length,30);
  const restored = [
   'aiStatus','date','dday','favorite','contact','breathing',
   'ambientSound','stopwatch','worldClock','steps','focusStats','moon',
  ];
  for(final k in restored){
   expect(pickerWidgetKinds, contains(k), reason:k);
   expect(widgetKinds, contains(k), reason:k);
  }
  for(final k in legacyWidgetKinds){
   expect(pickerWidgetKinds, isNot(contains(k)));
   expect(widgetKinds, contains(k));
  }
  expect(pickerWidgetKinds.toSet().length, pickerWidgetKinds.length);
 });
 test('pcBusy rule pruned and inert',(){
  expect(ruleConditions, ['meeting','charging']);
  final r=PanelRule.fromJson({'id':'1','condition':'pcBusy','panel':0,'kind':'clock'});
  expect(r, isNotNull);
  expect(const RuleContext(pcFresh:true,pcCpuPercent:99).matches(r!), isFalse);
 });
}
