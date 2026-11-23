// Pilot 11: combined headline facts are distinct from main-night accounting.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/pilot/pilot_flags.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/day_timeline/sleep_summary.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import '../support/sleep_disclosures.dart';
import '../wake_journal/wake_widgets_test.dart' show pumpWakePage;

final _onset=DateTime.utc(2026,10,26,0).millisecondsSinceEpoch ~/ 1000;
Map<String,dynamic> _night({required bool nap, int? total, bool omit=false}) => {
  'has_sleep':true,'duration_min':300,if(!omit) 'total_asleep_min':total,
  'in_bed_min':360,'efficiency':.8,'light_min':180,'deep_min':60,'rem_min':60,'awake_min':30,
  'onset_ts':_onset,'wake_ts':_onset+360*60,
  'hypnogram':[{'t':_onset,'stage':'light'},{'t':_onset+360*60,'stage':'awake'}],
  'periods': [
    {'is_main':true,'onset_ts':_onset,'wake_ts':_onset+360*60,'duration_min':300,
      'stages':{'light_min':180,'deep_min':60,'rem_min':60}},
    if(nap) {'is_main':false,'onset_ts':_onset+12*3600,'wake_ts':_onset+13*3600,
      'source':'confirmed','duration_min':total==null ? null : 60},
  ],
};
SleepData _detail({required bool nap,int? total,bool omit=false}) => SleepData(
  day:'2026-10-26',night:_night(nap:nap,total:total,omit:omit),
  timeline:{'naps':[if(nap) {'start':_onset+12*3600,'end':_onset+13*3600,
    'source':'confirmed','duration_min':total==null ? null : 60}]});
class _Repo extends LocalRepository {
  _Repo(this.night);
  final Map<String,dynamic> night;
  @override Future<Map<String,dynamic>> getProfile() async => {};
  @override Future<Map<String,dynamic>> getDayOverview(String day) async => {'readiness':70};
  @override Future<Map<String,dynamic>> getDayStrain(String day) async => {};
  @override Future<Map<String,dynamic>> getDaySleepV2(String day) async => night;
  @override Future<int> pendingActivityCount() async => 0;
}
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.ensureLoaded(); await Prefs.reload();
    await PilotFlags.set(PilotFlag.sleepSummary,true);
  });
  // why: adding naps changes headline TST, never main-night stage accounting.
  // # catches: substituting the combined total for main TST in stage ranges
  // or recomputing the stored efficiency as total asleep / main time in bed.
  // # reaches: a 5-hour main with a 1-hour accepted nap and stored 80% ratio.
  testWidgets('combined headline preserves main stage ranges and efficiency', (t) async {
    await pumpWakePage(t,SleepDetail(data:_detail(nap:true,total:360)));
    final summary=t.widget<SleepSummary>(find.byType(SleepSummary));
    expect((summary.inBedMin,summary.efficiency),(360,.8));
    await openSleepDisclosures(t);
    // Confidence is absent: the documented widest interval has half-width
    // Deep uses 75% of 60 = 45; Light inherits that absolute width.
    // Deep gives 15..105 and Light 180 gives 135..225.
    Finder label(String value)=>find.byWidgetPredicate((w)=>w is Text &&
      (w.data??'').replaceAll('\u2060','').replaceAll('\u00a0',' ')==value);
    expect(label('15m–1h 45m'),findsWidgets);
    expect(label('2h 15m–3h 45m'),findsWidgets);
  });
  for(final c in [
    (name:'accepted nap',nap:true,total:360,omit:false,label:'6h 00m'),
    (name:'unknown nap duration',nap:true,total:null,omit:false,label:'—'),
    (name:'no nap published total',nap:false,total:300,omit:false,label:'5h 00m'),
    (name:'no nap legacy total',nap:false,total:null,omit:true,label:'5h 00m'),
  ]) {
    // why: a known main duration must not mask an unknown contributing nap.
    // # catches: passing duration_min instead of the honest combined total.
    // # reaches: accepted naps coexist with a measured 300-minute main night.
    testWidgets('Summary headline ${c.name}',(t) async {
      await pumpWakePage(t,SleepDetail(data:_detail(nap:c.nap,total:c.total,omit:c.omit)));
      final summary=find.byType(SleepSummary);
      expect(summary,findsOneWidget);
      final widget=t.widget<SleepSummary>(summary);
      expect(widget.asleepMin,c.label=='—' ? null : c.nap ? 360 : 300);
      expect(find.descendant(of:summary,matching:find.byWidgetPredicate(
        (w)=>w is Text && w.data==c.label && w.style?.fontSize==F.n34.fontSize)),findsOneWidget);
      expect(widget.intervals.where((i)=>i.nap).length,c.nap ? 1 : 0);
      expect(widget.inBedMin,360);
      expect(widget.efficiency,.8);
      expect(find.descendant(of:summary,matching:find.text('80%')),findsOneWidget);
    });
    // why: Detail and Summary must report the same asleep headline.
    // # catches: fixing only Summary while the Detail answer retains main TST.
    // # reaches: the same 300+60 or unknown accepted-nap read model.
    testWidgets('Detail headline ${c.name}',(t) async {
      await PilotFlags.set(PilotFlag.sleepSummary,false);
      await pumpWakePage(t,SleepDetail(data:_detail(nap:c.nap,total:c.total,omit:c.omit)));
      final answer=find.byKey(const ValueKey('card:answer'));
      expect(answer,findsOneWidget);
      expect(t.widgetList<Text>(find.descendant(of:answer,matching:find.byType(Text))).first.data,c.label);
    });
    // why: Home must use the served aggregate without changing main stages.
    // # catches: updating Detail only or scaling stage totals to include naps.
    // # reaches: real calendar loader reads a separate accepted nap.
    testWidgets('Home headline ${c.name}',(t) async {
      final data=await HomeData.loadForDay(_Repo(_night(nap:c.nap,total:c.total,omit:c.omit)),'2026-10-26');
      final stages=data.sleepStages!;
      expect((stages.light,stages.deep,stages.rem,stages.awake),(180,60,60,30));
      final app=AppState.forTesting();
      addTearDown(app.dispose);
      t.view.physicalSize=const Size(1170,15600); t.view.devicePixelRatio=3;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(theme:buildTheme(Brightness.light),
        home:ChangeNotifierProvider<AppState>.value(value:app,
          child:Scaffold(body:HomeScreen(data:data,hour:9,now:DateTime.utc(2026,10,26,9))))));
      await t.pumpAndSettle();
      expect(data.sleepMin.value,c.label=='—' ? null : c.nap ? 360 : 300);
      expect(find.text(c.label),findsWidgets);
    });
  }
}
