// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Korean (`ko`).
class L10nKo extends L10n {
  L10nKo([String locale = 'ko']) : super(locale);

  @override
  String get a11yRestoreTitle => '접근성 자동 복구';

  @override
  String get searchKwA11yRestore => '접근성,복구,재연결,자동 복구,연결 끊김,권한,승인,ADB,Shizuku,Sui,root';

  @override
  String get a11yRestoreNeedsGrant => '권한 필요';

  @override
  String get a11yRestoreNotice => '켜두면 시스템 설정에서 접근성을 꺼도 자동으로 다시 켜져요. 휴대폰 제어를 끄려면 DSH Go 안에서 꺼주세요.';

  @override
  String get a11yRestoreForceStop => '강제 종료된 경우에는 DSH Go를 다시 열어야 복구돼요.';

  @override
  String get a11yRestoreGrant => '권한 허용 후 켜기';

  @override
  String get a11yRestoreGrantShizuku => 'Shizuku로 권한 부여';

  @override
  String get a11yRestoreGrantShizukuPermission => 'Shizuku 승인 후 권한 부여';

  @override
  String get a11yRestoreGrantAdb => '직접 ADB로 권한 부여';

  @override
  String get a11yRestoreRootNote => '승인된 root 연결을 통해 이 권한만 부여해요.';

  @override
  String get a11yRestoreSetup => 'Shizuku 또는 무선 디버깅 설정';

  @override
  String get a11yRestoreWaiting => 'Shizuku에서 권한을 허용해 주세요';

  @override
  String get a11yRestoreWaitingSui => 'Sui에서 권한을 허용해 주세요';

  @override
  String get a11yRestoreComputer => '컴퓨터에 연결해 아래 명령을 한 번 실행할 수도 있어요:';

  @override
  String get a11yRestoreCopy => '권한 명령 복사';

  @override
  String get a11yRestoreCopied => '권한 명령을 복사했어요';

  @override
  String get accessPickTitle => 'DSH Go가 어떤 일을 도와드릴까요?';

  @override
  String get accessPickMessage => '원하는 항목을 고른 뒤 하나씩 켤 수 있어요';

  @override
  String get accessPickConfirm => '선택 항목 켜기';

  @override
  String get accessSkip => '건너뛰기';

  @override
  String get accessFeatureFiles => '휴대폰 파일 읽기 및 쓰기';

  @override
  String get accessFeatureFilesNeeds => '파일 접근 권한이 필요해요';

  @override
  String get accessFeaturePet => '데스크톱 펫 및 플로팅 창';

  @override
  String get accessFeaturePetNeeds => '다른 앱 위에 표시 권한이 필요해요';

  @override
  String get accessFeaturePhone => '휴대폰 제어';

  @override
  String get accessFeaturePhoneNeeds => '접근성 및 알림 권한이 필요해요';

  @override
  String get accessFeatureBackground => '백그라운드에서 계속 실행';

  @override
  String get accessFeatureBackgroundNeeds => '작업이 끝나면 알려드려요. 알림 및 백그라운드 권한이 필요해요';

  @override
  String get accessFeatureVoice => '음성 입력';

  @override
  String get accessFeatureVoiceNeeds => '마이크 권한이 필요해요';

  @override
  String get accessFeatureAlerts => '응답 알림';

  @override
  String get accessFeatureAlertsNeeds => '알림 권한이 필요해요';

  @override
  String accessVoiceModel(int size) {
    return '오프라인 인식 지원, 약 $size MB 음성 모델 다운로드 필요';
  }

  @override
  String get accessVoiceMetered => '현재 모바일 데이터에 연결되어 있어 다운로드 시 데이터가 소모돼요';

  @override
  String get accessFilesRiskBody => 'AI가 앨범, 다운로드, 문서 등 휴대폰 파일을 읽고 수정할 수 있어요.';

  @override
  String accessStepCount(int index, int total) {
    return '$index / $total';
  }

  @override
  String get accessTurnOn => '켜러 가기';

  @override
  String get accessOpenSettings => '설정 열기';

  @override
  String get accessItsSet => '설정 완료';

  @override
  String get accessOpenAgain => '다시 열기';

  @override
  String get accessIsOn => '켜짐';

  @override
  String get accessNotOnYet => '아직 꺼져 있어요';

  @override
  String get accessDidYouSet => '방금 화면에서 권한을 켜셨나요?';

  @override
  String accessWhere(String path) {
    return '경로: $path';
  }

  @override
  String get accessOpenFailed => '시스템 설정을 열지 못했어요';

  @override
  String get accessMicTitle => '마이크 사용 허용';

  @override
  String get accessMicWhy => '음성 입력에 필요해요';

  @override
  String get accessStorageTitle => '파일 접근 허용';

  @override
  String get accessStorageWhy => 'AI가 앨범, 다운로드, 문서를 읽고 쓸 수 있게 해요';

  @override
  String get accessNotifyTitle => '알림 허용';

  @override
  String get accessNotifyWhy => '작업이 끝나거나 확인이 필요할 때 알려드려요';

  @override
  String get accessBatteryTitle => '백그라운드 실행 허용';

  @override
  String get accessBatteryWhy => '다른 앱으로 전환해도 작업이 그대로 이어져요';

  @override
  String get accessVendorBackgroundWhy => '화면이 꺼지거나 앱을 벗어나도 시스템이 네트워크를 끊거나 종료하지 않도록 해요';

  @override
  String get accessAutostartTitle => '자동 시작 허용';

  @override
  String get accessAutostartWhy => '시스템에 의해 종료된 뒤에도 스스로 복구할 수 있어요';

  @override
  String accessVivoAutostartPath(String app) {
    return '권한 관리 › 자동 시작 › $app';
  }

  @override
  String accessXiaomiAutostartPath(String app) {
    return '앱 관리 › $app › 자동 시작';
  }

  @override
  String get accessA11yTitle => '접근성 켜기';

  @override
  String get accessA11yWhy => '휴대폰 제어가 화면을 읽고 탭하는 데 필요해요';

  @override
  String get accessPopupTitle => '백그라운드 팝업 허용';

  @override
  String get accessPopupWhy => '휴대폰 제어가 끝난 뒤 DSH Go로 돌아올 수 있어요';

  @override
  String accessVivoPopupPath(String app) {
    return '권한 관리 › $app › 백그라운드 팝업 표시';
  }

  @override
  String accessXiaomiPopupPath(String app) {
    return '앱 관리 › $app › 기타 권한 › 백그라운드에서 팝업 창 표시';
  }

  @override
  String get accessOverlayTitle => '다른 앱 위에 표시 허용';

  @override
  String get accessOverlayWhy => '다른 앱 위에도 펫이 나타날 수 있어요';

  @override
  String get accessOverlayGreyed => '스위치가 비활성화되어 있나요?';

  @override
  String get accessRestrictedTitle => '먼저 제한된 설정을 허용해 주세요';

  @override
  String get accessRestrictedTap => '접근성에서 \'DSH 휴대폰 제어\'를 누르고 \'제한된 설정\' 팝업이 뜨면 확인을 누르세요';

  @override
  String get accessRestrictedMenu => '앱 정보 오른쪽 위 메뉴(⋮)를 눌러 \'제한된 설정 허용\'을 선택하세요';

  @override
  String get accessRestrictedAdvanced => '앱 정보의 \'고급 설정\'에서 \'제한된 설정 허용\'을 켜세요';

  @override
  String get accessRestrictedBack => '접근성으로 돌아가 \'DSH 휴대폰 제어\'를 켜세요';

  @override
  String get accessRestrictedHelp => '안내 보기';

  @override
  String get accessOpenA11y => '접근성 열기';

  @override
  String get accessOpenAppInfo => '앱 정보 열기';

  @override
  String get accessStateOn => '켜짐';

  @override
  String get accessStateOff => '꺼짐';

  @override
  String get accessStateVisited => '설정 확인함';

  @override
  String get accessStateUnknown => '설정하기';

  @override
  String get accessSummaryAllSet => '모두 설정 완료';

  @override
  String accessSummaryLeft(int count) {
    return '$count개 항목이 아직 꺼져 있어요';
  }

  @override
  String get accessSummaryMessage => '언제든 \'설정 › 일반 › 시스템 권한\'에서 추가로 켤 수 있어요';

  @override
  String get accessFinishFailed => '설정을 완료하지 못했어요';

  @override
  String accessVoiceDownload(int size) {
    return '음성 모델(약 $size MB)은 엔진이 준비되면 자동으로 다운로드돼요. 진행 상황은 \'설정 › 일반 › 음성 입력\'에서 볼 수 있어요';
  }

  @override
  String get accessPageTitle => '시스템 권한';

  @override
  String get accessPageSubtitle => '각 기능에 필요한 시스템 권한';

  @override
  String get activityThinkingUntangle => '음… 차근차근 풀어 볼게요';

  @override
  String get activityThinkingWorkThrough => '한 번 정리해 볼까요';

  @override
  String get activityThinkingGears => '두뇌 풀가동 중';

  @override
  String get activityThinkingSecond => '잠깐만요, 금방 정리돼요';

  @override
  String get activityThinkingSmoking => '머리가 뜨겁게 돌아가는 중';

  @override
  String get activityThinkingOnIt => '생각 중, 생각 중';

  @override
  String get activityThinkingNoRush => '잠시만요, 차분히 보고 있어요';

  @override
  String get activityThinkingPonder => '곰곰이 생각해 볼게요';

  @override
  String get activityThinkingLogic => '논리를 맞춰 보는 중';

  @override
  String get activityThinkingBrain => '머리를 굴려 볼게요';

  @override
  String get activityThinkingSort => '머릿속을 정리하는 중';

  @override
  String get activityThinkingMemory => '기억을 뒤적이는 중';

  @override
  String get activityThinkingStorm => '브레인스토밍 중';

  @override
  String get activityThinkingSavor => '음… 음미하는 중';

  @override
  String get activityThinkingMoment => '잠시만요, 생각 중이에요';

  @override
  String get activityThinkingHeadScratch => '긁적긁적…';

  @override
  String get activityThinkingPlayOut => '조금만 굴려 볼게요';

  @override
  String get activityThinkingLoading => '아이디어 불러오는 중';

  @override
  String get activityThinkingMulling => '이리저리 굴려 보는 중';

  @override
  String get activityThinkingBreakDown => '음… 쪼개서 살펴볼게요';

  @override
  String get activityThinkingTrain => '생각 열차 출발';

  @override
  String get activityThinkingSomething => '음… 뭔가 잡히는데요';

  @override
  String get activityThinkingJog => '아이디어 가볍게 워밍업 중';

  @override
  String get activityThinkingPicture => '잠깐, 그림이 그려졌어요';

  @override
  String get activityThinkingBubbles => '생각 방울 몽글몽글';

  @override
  String get activityThinkingWaves => '뇌파 전송 중';

  @override
  String get activityThinkingCoffee => '두뇌에 커피 내리는 중';

  @override
  String get activityThinkingDraft => '머릿속으로 초안 잡는 중';

  @override
  String get activityThinkingComing => '오, 감이 왔어요';

  @override
  String get activityThinkingBubbling => '아이디어가 보글보글';

  @override
  String get activityThinkingTackle => '좋아요, 소매 걷고 시작해요';

  @override
  String get activityThinkingSpark => '아이디어 반짝';

  @override
  String get activityThinkingLogicFirst => '먼저 논리부터 맞춰 볼게요';

  @override
  String get activityThinkingLocate => '지점을 짚어 보는 중';

  @override
  String get activityThinkingInvestigate => '하나씩 짚어 보는 중';

  @override
  String get activityThinkingGif => '생각중.gif';

  @override
  String get activityThinkingLook => '어디 한번 볼까요';

  @override
  String get activityThinkingInteresting => '음… 꽤 흥미로운데요';

  @override
  String get activityThinkingHands => '손 풀고 생각해 볼게요';

  @override
  String get activityThinkingFiveMinutes => '5분째, 큰 작업이네요';

  @override
  String get activityThinkingSerious => '이번엔 진지하게 가야겠어요';

  @override
  String get activityThinkingTricky => '생각보다 좀 꼬여 있네요';

  @override
  String get activityThinkingAscend => '득도하는 중';

  @override
  String get activityThinkingAlmostPromise => '진짜 거의 다 왔어요';

  @override
  String get activityThinkingLongWay => '지구를 한 바퀴 돌아왔네요';

  @override
  String get activityThinkingWrapping => '마무리하는 중이에요';

  @override
  String get activityThinkingSong => '노래 한 곡만 들을 시간 주세요';

  @override
  String get activityThinkingBigMove => '큰 거 한 방 준비 중';

  @override
  String get activityThinkingSimple => '이 요청 정말 간단하네요 (아님)';

  @override
  String get activityThinkingOneMinute => '1분째, 아직 생각하는 중';

  @override
  String get activityThinkingChallenge => '이 문제 꽤 만만치 않네요';

  @override
  String get activityThinkingDig => '조금 더 파고들어 볼게요';

  @override
  String get activityThinkingNotSimple => '단순한 문제가 아니네요';

  @override
  String get activityThinkingDeep => '점점 더 깊어지고 있어요';

  @override
  String get activityThinkingBurning => '뇌세포 풀연소 중';

  @override
  String get activityThinkingNearlyClear => '구름이 슬슬 걷히고 있어요';

  @override
  String get activityThinkingTwisty => '좀 복잡하게 얽혀 있네요…';

  @override
  String get activityThinkingWorkout => '두뇌 트레이닝 중…';

  @override
  String get activityThinkingStay => '잠깐만요, 거의 다 됐어요';

  @override
  String get activityThinkingCloser => '음, 꼼꼼히 따져 볼게요';

  @override
  String get activityThinkingThirtySeconds => '30초 경과, 침착하게 가는 중';

  @override
  String get activityThinkingSoon => '조금만 기다려 주세요, 곧 나와요';

  @override
  String get activityThinkingAnotherPass => '한 번 더 살펴볼게요';

  @override
  String get activityThinkingTrack => '집중 유지, 흐름 좋아요';

  @override
  String get activityThinkingLead => '실마리가 보이기 시작했어요';

  @override
  String get activityThinkingCircles => '빙글빙글…';

  @override
  String get activityThinkingAnyMoment => '금방이에요, 금방';

  @override
  String get activityThinkingStillLocate => '아직 원인을 좁히는 중';

  @override
  String get activityWaitingCall => '모델 호출 중…';

  @override
  String get activityWaitingOnWay => '모델이 달려오는 중';

  @override
  String get activityWaitingSpeak => '첫마디 기다리는 중…';

  @override
  String get activityWaitingWords => '말을 고르는 중';

  @override
  String get activityWaitingAwake => '모델 깨우는 중…';

  @override
  String get activityWaitingStretch => '기지개 켜는 중';

  @override
  String get activityWaitingYawn => '모델이 하품했어요';

  @override
  String get activityWaitingComing => '모델: 지금 가요!';

  @override
  String get activityWaitingText => '첫 글자 기다리는 중';

  @override
  String get activityWaitingQueue => '아직 줄 서 있는 중';

  @override
  String get activityWaitingBrew => '답변을 뜸 들이는 중';

  @override
  String get activityWaitingWater => '모델이 물 한 모금 마시는 중';

  @override
  String get activityWaitingWarmup => '워밍업 기다리는 중';

  @override
  String get activityWaitingMeditate => '모델 명상 중';

  @override
  String get activityWaitingBlink => '눈 한 번 깜빡일 시간';

  @override
  String get activityWaitingMoment => '잠시만 기다려 달래요';

  @override
  String get activityWritingWords => '문장을 다듬는 중';

  @override
  String get activityWritingTyping => '타닥타닥 작성 중';

  @override
  String get activityWritingInspired => '필력이 술술 풀리는 중';

  @override
  String get activityWritingOnIt => '쓰고 있어요, 쓰고 있어요';

  @override
  String get activityWritingCareful => '단어 하나하나 고르는 중';

  @override
  String get activityWritingFlow => '막힘없이 술술 쓰는 중';

  @override
  String get activityWritingPlain => '알기 쉽게 풀어 쓰는 중';

  @override
  String get activityWritingIdeas => '생각을 글로 옮기는 중';

  @override
  String get activityWritingKeys => '키보드 두드리는 중';

  @override
  String get activityWritingAlmost => '거의 다 썼어요';

  @override
  String get activityWritingTell => '차근차근 들려드릴게요';

  @override
  String get activityWritingFast => '폭풍 타이핑 중';

  @override
  String get activityWritingBreeze => '손끝에서 바람이 부는 중';

  @override
  String get activityWritingFormat => '보기 좋게 정리하는 중';

  @override
  String get activityNightAscend => '야간 모드 돌입…';

  @override
  String get activityNightHello => '심야 출석 체크';

  @override
  String get activityNightOwl => '당신도 올빼미족이군요';

  @override
  String get activityNightMoon => '달이 떠 있으면 나도 깨어 있어요';

  @override
  String get activityNightSlow => '밤이라 머리가 좀 느려도 봐 주세요';

  @override
  String get activityNightChampion => '밤샘 챔피언 등장';

  @override
  String get activityNightSleepy => '졸리지만 해낼 수 있어요';

  @override
  String get activityNightMidnight => '자정 넘어서도 풀가동';

  @override
  String get activityNightOpen => '심야 영업 중';

  @override
  String get activityNightStars => '별들도 다 자는 시간';

  @override
  String get activityNightDawn => '새벽까지 불태우는 중';

  @override
  String get activityWeekendChill => '주말엔 살짝 여유롭게';

  @override
  String get activityWeekendHere => '주말에도 함께해요!';

  @override
  String get activityWeekendCompany => '쉬는 날에도 곁에 있어요';

  @override
  String get activityWeekendOnline => '주말 무휴 가동 중';

  @override
  String get activityWeekendSneak => '주말에 몰래 열일 중';

  @override
  String get activityWeekendWorking => '주말에도 달리는 중인가요?';

  @override
  String get activityWeekendMode => '주말 모드 ON';

  @override
  String get activityWeekendBugs => '주말 버그 사냥 중';

  @override
  String get activityWeekendSkin => '주말 한정 분위기';

  @override
  String get activityNewYearCheers => '새해 복 많이 받으세요!';

  @override
  String get activityNewYearDay => '행복한 새해 첫날';

  @override
  String get activityNewYearBugs => '새해, 그리고 새로운 버그';

  @override
  String get activityNewYearFirstLine => '올해의 첫 번째 코드';

  @override
  String get activityNewYearWork => '올해도 힘차게 출발';

  @override
  String get activityValentineCode => '밸런타인데이에도 코딩 중';

  @override
  String get activityValentineLove => '역시 코드는 진심';

  @override
  String get activityValentineDate => '오늘 데이트 없나요?';

  @override
  String get activityValentineKeyboard => '키보드가 내 장미꽃';

  @override
  String get activityPiDay => '파이 데이 축하해요';

  @override
  String get activityPiCircle => '오늘따라 원이 더 동그랗네요';

  @override
  String get activityAprilFools => '만우절이에요';

  @override
  String get activityAprilBug => '이 버그, 장난이죠?';

  @override
  String get activityAprilErrors => '가짜 오류 조심하세요';

  @override
  String get activityAprilKidding => '농담이에요, 오류 없어요';

  @override
  String get activityLaborWorking => '근로자의 날에도 열일 중';

  @override
  String get activityLaborPride => '땀 흘리는 보람';

  @override
  String get activityLaborSpirit => '오늘도 성실 모드 풀가동';

  @override
  String get activityChildrenDay => '어린이날 축하해요';

  @override
  String get activityChildrenHeart => '마음만은 늘 어린이';

  @override
  String get activityChildrenCode => '오늘은 코드도 귀엽게';

  @override
  String get activityProgrammerCheers => '1024 프로그래머의 날 축하해요';

  @override
  String get activityProgrammerDay => '오늘은 프로그래머의 날';

  @override
  String get activityProgrammer1024 => '1024, 즐거운 코딩 데이';

  @override
  String get activityProgrammerCode => '프로그래머의 날에도 코딩 중';

  @override
  String get activityHalloween => '해피 할로윈';

  @override
  String get activityHalloweenTreat => '사탕 안 주면 장난칠 거예요';

  @override
  String get activityHalloweenCode => '코드도 가끔은 오싹하죠';

  @override
  String get activityChristmasEve => '메리 크리스마스 이브';

  @override
  String get activityChristmasEveThinking => '크리스마스 이브에도 배포 중';

  @override
  String get activityChristmasEveGift => '오늘 밤 코딩하면 선물이 기다려요';

  @override
  String get activityChristmas => '메리 크리스마스';

  @override
  String get activityChristmasCompany => '크리스마스에도 함께해요';

  @override
  String get activityChristmasEgg => '크리스마스 한정 이스터에그';

  @override
  String get activityChristmasReindeer => '루돌프가 코드를 배달 중';

  @override
  String get activityYearEndEve => '올해의 마지막 밤';

  @override
  String get activityYearEndLast => '올해 마지막 한 판';

  @override
  String get activityYearEndReady => '새해 맞이 준비 완료';

  @override
  String get activityYearEndSeeYou => '내년에 만나요!';

  @override
  String get activityZodiacRat => '쥐';

  @override
  String get activityZodiacOx => '소';

  @override
  String get activityZodiacTiger => '호랑이';

  @override
  String get activityZodiacRabbit => '토끼';

  @override
  String get activityZodiacDragon => '용';

  @override
  String get activityZodiacSnake => '뱀';

  @override
  String get activityZodiacHorse => '말';

  @override
  String get activityZodiacGoat => '양';

  @override
  String get activityZodiacMonkey => '원숭이';

  @override
  String get activityZodiacRooster => '닭';

  @override
  String get activityZodiacDog => '개';

  @override
  String get activityZodiacPig => '돼지';

  @override
  String get activityLunarCheers => '설날 복 많이 받으세요!';

  @override
  String get activityLunarCode => '명절에도 코딩하는 열정';

  @override
  String get activityLunarEnvelope => '세뱃돈 주세요';

  @override
  String get activityLunarSpring => '행복한 설 연휴';

  @override
  String get activityLunarGreeting => '새해 복 많이 받으세요';

  @override
  String get activityLunarCodeGreeting => '코드도 새해 인사드려요';

  @override
  String get activityRareSsr => 'SSR! 희귀 이스터에그';

  @override
  String get activityRareUr => 'UR 드롭!';

  @override
  String get activityRareLegend => '전설 등급 등장!';

  @override
  String get activityRareOrange => '황금빛 대박!';

  @override
  String get activityRareEgg => '이스터에그 당첨';

  @override
  String get activityRareChosen => '선택받은 순간';

  @override
  String get activityRareHidden => '히든 에디션 발견';

  @override
  String get activityRareChat => '숨겨진 대사 해금';

  @override
  String get activityRareMax => '희귀도 MAX';

  @override
  String get activityRareLucky => '행운이 따르는 날';

  @override
  String get activityRareCritical => '치명타 적중!';

  @override
  String get activityRareNextLevel => '차원이 다른 발상';

  @override
  String get activityFailCrash => '어이쿠, 미끄러졌네요';

  @override
  String get activityFailOops => '앗, 이런';

  @override
  String get activityFailRun => '실행이 안 됐어요';

  @override
  String get activityFailTrip => '살짝 넘어졌어요';

  @override
  String get activityFailWrong => '이건 아닌 것 같아요';

  @override
  String get activityFailHiccup => '작은 차질이 생겼어요';

  @override
  String get activityFailBroken => '잘 안 먹히네요';

  @override
  String get activityFailLocal => '제 컴에서는 됐는데요';

  @override
  String get activityFailYesterday => '어제까지는 됐는데';

  @override
  String get activityFailTough => '만만치 않네요';

  @override
  String get activityFailCrack => '와르르 무너졌네요';

  @override
  String get activityFailPressure => '슬슬 압박이 오네요';

  @override
  String get activityFailCareless => '방심했네요';

  @override
  String get activityFailSlip => '손이 미끄러졌어요';

  @override
  String get activityFailTryAgain => '다른 방법으로 다시 해 볼게요';

  @override
  String get activityFailChance => '한 번만 더 기회를 주세요';

  @override
  String get activityTestGreen => '테스트 올 그린';

  @override
  String get activityTestAllGreen => '전부 통과, 개운해요';

  @override
  String get activityTestFirstTry => '한 번에 통과!';

  @override
  String get activityTestNoErrors => '오류 없음';

  @override
  String get activityTestPassed => '통과했어요!';

  @override
  String get activityTestSolid => '탄탄하네요';

  @override
  String get activityTestRed => '빨간불, 어디가 깨졌는지 볼게요';

  @override
  String get activityTestInvestigate => '테스트 실패, 원인을 찾는 중';

  @override
  String get activityTestStubborn => '고집 센 테스트가 하나 있네요';

  @override
  String get activityTestFix => '빨간불, 조금 더 손볼게요';

  @override
  String get activityGitCommitSave => '커밋 완료, 저장했어요';

  @override
  String get activityGitSaved => '안전하게 저장됨';

  @override
  String get activityGitCommitRelief => '커밋 한 방, 마음 편해요';

  @override
  String get activityGitPushed => '푸시 완료';

  @override
  String get activityGitPushDone => '푸시 완료, 출발!';

  @override
  String get activityGitCodeOut => '코드가 밖으로 나갔어요';

  @override
  String get activityInstallDone => '의존성 설치 완료';

  @override
  String get activityInstallInternet => '인터넷 절반을 내려받았어요';

  @override
  String get activityInstallPackages => '패키지 모두 준비 완료';

  @override
  String get activityMilestoneFive => '도구 x5, 감 잡았어요';

  @override
  String get activityMilestoneTen => '도구 콤보 x10';

  @override
  String get activityMilestoneTwenty => '도구 x20, 거침없이 달리는 중';

  @override
  String get activityMilestoneFifty => '도구 x50, 열일의 정석';

  @override
  String get activityRetryWait => '잠시만요, 다시 시도 중';

  @override
  String get activityRetryBackoff => '거절돼서 잠깐 숨 고르는 중';

  @override
  String get activityRetryKnock => '다시 한번 두드려 볼게요';

  @override
  String get activityRateLimited => '요청 제한에 걸려 잠시 쉬었다 갈게요';

  @override
  String get activityRate429 => '429 응답, 숨 돌리고 다시 시도해요';

  @override
  String get activityRateQueue => '줄 선 사람이 좀 많네요';

  @override
  String get activityCompactContext => '컨텍스트 정리하는 중…';

  @override
  String get activityCompactBag => '가방 정리하는 중…';

  @override
  String get activityCompactSpace => '공간 비우는 중';

  @override
  String get activityCompactMemory => '기억 다이어트 중';

  @override
  String get activityCompactChats => '지난 대화 묶어 두는 중';

  @override
  String get activityReminderWater => '30분 지났어요, 물 한 잔 어때요?';

  @override
  String get activityReminderTenMinutes => '10분 경과, 꽤 큰 작업이네요';

  @override
  String get activityDiffTitle => '이번 턴 변경 사항';

  @override
  String get activityDiffCopied => '패치를 복사했어요';

  @override
  String get activityDiffNoWrap => '줄바꿈 끄기';

  @override
  String get activityDiffWrap => '자동 줄바꿈';

  @override
  String get activityDiffCopy => '패치 복사';

  @override
  String get activityDiffEmpty => '빈 파일이라 표시할 변경 사항이 없어요';

  @override
  String get activityDiffNewFile => '새 파일';

  @override
  String get activityDiffUnknownLines => '행 번호 알 수 없음';

  @override
  String get activityDiffCopyPath => '경로 복사';

  @override
  String get activityThinking => '추론';

  @override
  String get activityReplyInterrupted => '답변 (중단됨)';

  @override
  String get activityWaitingApproval => '승인 대기 중';

  @override
  String get activityWaitingAnswer => '답변 대기 중';

  @override
  String get activityWriting => '답변 작성 중';

  @override
  String get activityThinkingNow => '추론 중';

  @override
  String get activityRetrying => '다시 시도 중';

  @override
  String get activityCompacting => '컨텍스트 압축 중';

  @override
  String get activityVerbRun => '실행';

  @override
  String get activityVerbWrite => '쓰기';

  @override
  String get activityVerbEdit => '수정';

  @override
  String get activityVerbImage => '이미지 보기';

  @override
  String get activityVerbRead => '읽기';

  @override
  String get activityVerbFind => '찾기';

  @override
  String get activityVerbSearch => '검색';

  @override
  String get activityVerbWebSearch => '웹 검색';

  @override
  String get activityVerbWebView => '웹 보기';

  @override
  String get activityVerbSubagent => '서브 에이전트 파견';

  @override
  String get activityVerbTodo => '할 일 업데이트';

  @override
  String get activitySecretHide => '키 숨기기';

  @override
  String get activitySecretShow => '키 표시';

  @override
  String get activitySlashNoMatch => '일치하는 명령이 없어 일반 메시지로 전송해요';

  @override
  String get activitySlashCommands => '명령';

  @override
  String get activitySlashEnterArgs => '인수를 입력한 뒤 전송';

  @override
  String get activitySlashRunIntent => '명령 · 실행';

  @override
  String get activitySlashInsertIntent => '명령 · 입력';

  @override
  String get activitySlashSkillIntent => '스킬 · 입력';

  @override
  String get activityStepTitle => '단계 세부 정보';

  @override
  String get activityStepMissing => '이 단계는 불러온 기록에 없어요';

  @override
  String get activityStepQuestion => '질문';

  @override
  String get activityStepSuccess => '성공';

  @override
  String get activityStepIncomplete => '결과 불완전';

  @override
  String get activityStepNeedsPermission => '승인 필요';

  @override
  String get activityTools => '도구';

  @override
  String get activityStepDispatched => '전송됨';

  @override
  String get activityStepExecution => '실행';

  @override
  String get activityStepLocation => '위치';

  @override
  String get activityStepArguments => '인수';

  @override
  String get activityStepChanges => '변경 내용';

  @override
  String get activityStepFullScreen => '전체 화면 보기';

  @override
  String get activityStepReadContent => '읽은 내용';

  @override
  String get activityStepWrittenContent => '쓴 내용';

  @override
  String get activityStepError => '오류';

  @override
  String get activityOutput => '출력';

  @override
  String get activityStepResult => '결과';

  @override
  String get activityStepDeclined => '이 도구 호출을 거부했어요';

  @override
  String get activityStepNoOutput => '출력 없음';

  @override
  String get activityStepStart => '시작';

  @override
  String get activityDuration => '소요 시간';

  @override
  String get activityFirstToken => '첫 토큰';

  @override
  String get activityStepGeneration => '생성';

  @override
  String get activityStepSpeed => '속도';

  @override
  String get activityModel => '모델';

  @override
  String get activityStepTiming => '시간 측정';

  @override
  String get activityUsage => '사용량';

  @override
  String get activityInput => '입력';

  @override
  String get activityStepCacheHit => '  캐시 적중';

  @override
  String get activityStepCacheMiss => '  미적중';

  @override
  String get activityStepCacheWrite => '  캐시 쓰기';

  @override
  String get activityStepReasoning => '  추론';

  @override
  String get activityStepAnswer => '  답변';

  @override
  String get activityStepThinking => '추론 과정';

  @override
  String get activityStepExplanation => '설명';

  @override
  String get activityStepToolCalls => '이 단계에서 호출한 도구';

  @override
  String get activityStepProcessing => '모델 처리 중';

  @override
  String get activityApprovalAllowed => '허용됨';

  @override
  String get activityApprovalUnanswered => '응답 없음';

  @override
  String get activityApprovalAnswered => '답변 완료';

  @override
  String get activityToolRead => '읽기';

  @override
  String get activityToolWrite => '쓰기';

  @override
  String get activityToolCall => '도구 호출';

  @override
  String get activityTraceTitle => '이번 턴 기록';

  @override
  String get activityTraceNotLoaded => '이번 턴의 기록이 아직 로드되지 않았어요';

  @override
  String get activityTraceOutputLimit => '출력 한도 도달';

  @override
  String get activityTraceEngineRestarted => '이번 턴이 중단됨';

  @override
  String get activityTraceBlocked => '차단됨';

  @override
  String get activityTraceHeading => '이번 턴 기록  ';

  @override
  String get activityTraceWaiting => '대기 중';

  @override
  String get activityTraceNoSteps => '이번 턴에는 측정된 단계가 없어요';

  @override
  String get activityUsageInputIncludesCache => '입력에 캐시 적중 포함';

  @override
  String get activityCacheHit => '캐시 적중';

  @override
  String get activitySummaryTodo => '할 일을 업데이트했어요';

  @override
  String get activityUsageBalance => 'DeepSeek 잔액';

  @override
  String get activityUsageContext => '컨텍스트';

  @override
  String get activityUsageChat => '이 채팅';

  @override
  String get activityUsageAfterMessage => '메시지를 보내면 표시돼요';

  @override
  String get activityUsageWaiting => '컨텍스트 사용량 데이터 대기 중';

  @override
  String get activityUsageProjected => '다음 요청 예상';

  @override
  String get activityUsageLastRequest => '마지막 요청';

  @override
  String get activityUsageBreakdownEstimate => '항목별로 별도 추정해 합계와 약간 차이가 있을 수 있어요';

  @override
  String get activityUsageCumulativeInput => '누적 입력';

  @override
  String get activityUsageContextFull => '컨텍스트가 거의 찼어요. /compact를 보내 압축해 보세요';

  @override
  String get activitySpanZero => '0초';

  @override
  String get activitySpanTiny => '<0.1초';

  @override
  String activityTokensTenThousands(String value) {
    return '$value만';
  }

  @override
  String activityTokensHundredMillions(String value) {
    return '$value억';
  }

  @override
  String activityUsageContextSemantics(String percent) {
    return '컨텍스트 $percent 사용됨, 사용량 보기';
  }

  @override
  String activityUsageSystemTokens(String tokens) {
    return '시스템 $tokens';
  }

  @override
  String activityUsageToolTokens(String tokens) {
    return '도구 $tokens';
  }

  @override
  String activityUsageMessageTokens(String tokens) {
    return '메시지 $tokens';
  }

  @override
  String activityUsageTurns(int count) {
    return '총 $count턴';
  }

  @override
  String activityUsageCacheWriteTokens(String tokens) {
    return '캐시 쓰기 $tokens';
  }

  @override
  String activitySummaryCommands(int count) {
    return '명령 $count개 실행';
  }

  @override
  String activitySummaryEditedFiles(int count) {
    return '파일 $count개 수정';
  }

  @override
  String activitySummaryReadFiles(int count) {
    return '파일 $count개 읽음';
  }

  @override
  String activitySummarySearches(int count) {
    return '$count회 검색';
  }

  @override
  String activitySummaryWeb(int count) {
    return '웹 $count회 사용';
  }

  @override
  String activitySummarySubagents(int count) {
    return '서브 에이전트 $count회 호출';
  }

  @override
  String activitySummaryOther(int count) {
    return '기타 도구 $count회 호출';
  }

  @override
  String activitySummaryTotal(int count) {
    return '도구 $count개 사용';
  }

  @override
  String activityDiffBlockMarker(int index, int total) {
    return '@@ $index/$total번째 변경 @@';
  }

  @override
  String activityDiffEditMarker(int index, int total) {
    return '$index번째 수정 (총 $total회)';
  }

  @override
  String activityTraceSpanSemantics(String title, String detail, String duration) {
    return '$title $detail, 소요 시간 $duration';
  }

  @override
  String activityTraceGroupSemantics(String label, String duration) {
    return '$label, 소요 시간 $duration';
  }

  @override
  String activityTraceEstimatedCost(String cost) {
    return '$cost (공식 단가 기준 추정)';
  }

  @override
  String activityTraceReasoningTokens(String tokens) {
    return '이 중 추론 $tokens';
  }

  @override
  String activityStepPosition(int turn, Object step) {
    return '$turn턴 · $step단계';
  }

  @override
  String activityStepTokenSpeed(String speed) {
    return '$speed 토큰/초';
  }

  @override
  String activityStepRetryCount(int count) {
    return '$count회';
  }

  @override
  String activityStepTruncated(String text, int count) {
    return '$text\n… (앞 ${count}k자만 표시, 전문은 복사해서 확인)';
  }

  @override
  String activityStepLiveElapsed(String elapsed, String suffix) {
    return '$elapsed · 진행 중$suffix';
  }

  @override
  String activityStepCopySection(String title) {
    return '$title 복사';
  }

  @override
  String activityStepCopiedSection(String title) {
    return '$title 복사됨';
  }

  @override
  String activitySlashDescriptionArgs(String description) {
    return '$description · 인수를 입력한 뒤 전송';
  }

  @override
  String activitySpanSecondsText(String seconds) {
    return '$seconds초';
  }

  @override
  String activitySpanSeconds(int seconds) {
    return '$seconds초';
  }

  @override
  String activitySpanMinutesSeconds(int minutes, String seconds) {
    return '$minutes분 $seconds초';
  }

  @override
  String activitySpanHoursMinutes(int hours, String minutes) {
    return '$hours시간 $minutes분';
  }

  @override
  String activityCostUnderCent(String symbol) {
    return '${symbol}0.01 미만';
  }

  @override
  String activityCostApprox(String symbol, String amount) {
    return '약 $symbol$amount';
  }

  @override
  String activitySpanRetries(int count) {
    return '$count회 재시도';
  }

  @override
  String activitySpanToolCalls(int count) {
    return '도구 $count개 호출 선택';
  }

  @override
  String activityRunningItems(int count) {
    return '외 $count개 항목';
  }

  @override
  String activityRetryAttempt(int count) {
    return '$count회째';
  }

  @override
  String activityDiffFileCount(int count) {
    return '파일 $count개';
  }

  @override
  String activityDiffFileSemantics(String path, int added, int removed) {
    return '$path, $added줄 추가, $removed줄 삭제';
  }

  @override
  String activityDiffEditNumber(int edit) {
    return '$edit번째 수정';
  }

  @override
  String activityDiffHunkNumber(int index) {
    return '$index번째 변경';
  }

  @override
  String activityDiffFromLine(int line) {
    return '$line행부터';
  }

  @override
  String activityDiffEditCount(int count) {
    return '$count회 수정';
  }

  @override
  String activityLunarZodiac(String animal) {
    return '$animal의 해 복 많이 받으세요';
  }

  @override
  String activityReminderHours(int hours) {
    return '$hours시간째 쉬지 않고 달리고 있어요. 잠깐 쉴까요?';
  }

  @override
  String get activityStepModelRequest => '모델 요청 1회';

  @override
  String activityStepModelRequestDetail(String detail) {
    return '모델 요청 1회 · $detail';
  }

  @override
  String activityUsageEstimatedCost(String symbol, String amount) {
    return '약 $symbol$amount';
  }

  @override
  String activitySlashCommandSemantics(String label, String name) {
    return '$label, /$name';
  }

  @override
  String get activityQuotaTitle => '구독 할당량';

  @override
  String get activityQuotaRefresh => '할당량 새로고침';

  @override
  String get activityQuotaPermissionDenied => '이 구독에서는 할당량을 조회할 수 없어요';

  @override
  String get activityQuotaAuthError => '로그인이 만료되었거나 권한이 없어요. 구독 계정에 다시 로그인해 주세요';

  @override
  String get activityQuotaNetworkError => '네트워크 연결에 실패했어요. 잠시 후 다시 시도해 주세요';

  @override
  String get activityQuotaRateLimited => '조회가 너무 잦아요. 잠시 후 다시 시도해 주세요';

  @override
  String get activityQuotaLoading => '구독 할당량 조회 중…';

  @override
  String get activityQuotaUnavailable => '지금은 할당량을 불러올 수 없어요. 잠시 후 다시 시도해 주세요';

  @override
  String get activityQuotaUnsupported => '이 호스트에서는 할당량 조회를 지원하지 않아요';

  @override
  String get activityQuotaSignedOut => '구독 계정에 로그인되지 않았어요';

  @override
  String get activityQuotaPrimary => '기본 한도';

  @override
  String get activityQuotaSecondary => '보조 한도';

  @override
  String get activityQuotaFiveHour => '5시간';

  @override
  String get activityQuotaSevenDay => '7일';

  @override
  String get activityQuotaSevenDaySonnet => '7일 · Sonnet';

  @override
  String get activityQuotaSevenDayOpus => '7일 · Opus';

  @override
  String activityQuotaUsed(String value) {
    return '$value 사용됨';
  }

  @override
  String activityQuotaReset(String time) {
    return '초기화 시각: $time';
  }

  @override
  String get activityToolListSeparator => ', ';

  @override
  String get activityTipTapTrace => '이 배지를 누르면 이번 턴 전체 기록을 볼 수 있어요';

  @override
  String get activityTipHoldSpeed => '이 배지를 길게 누르면 실시간 출력 속도를 볼 수 있어요';

  @override
  String get activityTipSteer => 'AI가 작업할 때 바로 메시지를 보내 개입할 수 있어요';

  @override
  String get activityTipSendModes => '전송 버튼을 길게 누르면 대기열이나 중단을 고를 수 있어요';

  @override
  String get activityTipSlash => '/ 를 입력하면 모든 빠른 명령을 열 수 있어요';

  @override
  String get activityTipMention => '@ 를 입력해 파일이나 이전 채팅을 인용해 보세요';

  @override
  String get activityTipCompact => '/compact 를 보내면 현재 컨텍스트를 압축할 수 있어요';

  @override
  String get activityTipPlan => '/plan 으로 먼저 계획하고 실행하는 모드를 전환해요';

  @override
  String get activityTipGoal => '/goal 로 긴 작업에 명확한 목표를 세워 보세요';

  @override
  String get activityTipExport => '/export 로 채팅 전체를 ZIP으로 묶어 내보낼 수 있어요';

  @override
  String get activityTipSwipePanel => '채팅 화면에서 왼쪽으로 스와이프하면 정보와 빠른 패널이 열려요';

  @override
  String get activityTipHoldSettings => '설정 톱니바퀴를 길게 누르면 바로 설정을 검색해요';

  @override
  String get activityTipFork => '답변을 길게 눌러 분기하거나 다시 답변받을 수 있어요';

  @override
  String get activityTipEditResend => '보낸 메시지를 길게 눌러 수정하고 다시 보낼 수 있어요';

  @override
  String get activityTipVoiceCall => '\'+\'를 눌러 언제든 말을 끼어들 수 있는 음성 통화를 시작해요';

  @override
  String get activityTipReadAloud => '답변 아래 읽어주기를 눌러 다른 일을 하며 들을 수 있어요';

  @override
  String get activityTipShareReplay => '공유한 채팅 링크는 재생하고 이어서 대화할 수 있어요';

  @override
  String get activityTipArchiveRestore => '보관한 채팅도 검색에서 다시 찾을 수 있어요';

  @override
  String get activityTipWebMode => '언제든 전체 DSH Web 모드로 전환할 수 있어요';

  @override
  String get activityTipRemoteHosts => 'DSH Remote나 SSH로 내 컴퓨터에 연결할 수 있어요';

  @override
  String get activityTipAllFeatures => '채팅 목록 하단 둥근 버튼으로 모든 기능에 바로 가요';

  @override
  String get activityTipPetDrag => '펫을 좌우로 끌어 옮기고, 길게 눌러 바꿀 수 있어요';

  @override
  String get activityTipCompanionPat => '컴패니언 하우스에서 머리 쓰다듬기는 토큰이 들지 않아요';

  @override
  String get activityTipTavern => '태번에서 캐릭터 카드를 불러와 API 키로 바로 대화해요';

  @override
  String get activityTipWorkshop => '워크숍에서 새 테마와 펫을 받아 보세요';

  @override
  String get activityTipSchedules => '자동화 작업으로 AI가 정해진 시간에 알아서 일하게 해요';

  @override
  String get activityTipAndroidFloatPet => '펫 플로팅 창을 켜면 다른 앱에서도 알림을 받아요';

  @override
  String get activityTipAndroidSnapAsk => '플로팅 펫을 길게 눌러 한 번에 화면 캡처 후 질문해요';

  @override
  String get activityTipAndroidPetJump => '플로팅 펫을 두 번 눌러 대기 중인 채팅으로 바로 가요';

  @override
  String get activityTipAndroidPhoneControl => '휴대폰 제어를 켜면 AI가 화면을 대신 눌러 작업해요';

  @override
  String get activityTipIosLiveActivity => '실시간 알림을 켜면 다이내믹 아일랜드에서 진행 상황을 봐요';

  @override
  String get activityTipIosPetPip => '펫 화면 속 화면을 켜면 앱을 전환해도 상태를 볼 수 있어요';

  @override
  String get activityTipIosLinux => '로컬 엔진에 Alpine Linux 환경을 추가할 수 있어요';

  @override
  String get activityTipIosPhoneControl => '휴대폰 제어는 로컬 개발자 연결을 지원해요';

  @override
  String get activityTipOhosSystemActions => '시스템 작업을 켜면 앱 열기와 일정 설정을 도와줘요';

  @override
  String get activityTipOhosLinux => '설정에서 Linux 환경을 켜고 명령줄을 실행해 보세요';

  @override
  String get activityTipOhosWidget => '컴패니언 하우스 홈 화면 카드를 추가해 한 번에 들어가요';

  @override
  String get agentApiKeyUseAccount => '계정으로 로그인';

  @override
  String get agentApiKeyAccountSignedIn => '로그인됨';

  @override
  String get agentApiKeyAccountBrowser => '브라우저에서 ChatGPT 계정으로 로그인';

  @override
  String get agentApiKeyUse => 'API 키 사용';

  @override
  String get agentApiKeyClaudeHint => 'Anthropic 공식 또는 DeepSeek, Kimi, Zhipu 등 호환 서비스';

  @override
  String get agentApiKeyCodexHint => 'OpenAI 공식 또는 Responses API 호환 서비스';

  @override
  String get agentApiKeyUseGemini => 'Gemini API 키 사용';

  @override
  String get agentApiKeyGeminiHint => 'Google AI Studio에서 발급한 키';

  @override
  String get agentApiKeyGeminiHelper => 'Google AI Studio에서 발급해요. 호스트에만 저장되며 저장 후에는 다시 표시되지 않아요';

  @override
  String get agentApiKeyNewChatsOnly => '변경 사항은 새로 시작하는 채팅부터 적용돼요. 이미 열린 채팅은 그대로 유지돼요.';

  @override
  String agentApiKeySwitched(String name) {
    return '앞으로 새로 시작하는 채팅은 $name API 키를 사용해요';
  }

  @override
  String agentApiKeySwitchFailed(String reason) {
    return '전환하지 못했어요: $reason';
  }

  @override
  String agentApiKeyRemoveTitle(String name) {
    return '$name API 키를 삭제할까요?';
  }

  @override
  String get agentApiKeyRemoveBody => '호스트에 저장된 키도 함께 삭제돼요. 이미 열린 채팅에는 영향을 주지 않아요.';

  @override
  String get agentApiKeyProvider => '제공업체';

  @override
  String get agentApiKeyOfficial => '공식';

  @override
  String get agentApiKeyCustom => '사용자 지정';

  @override
  String get agentApiKeyCustomClaudeHint => 'Anthropic API 호환 엔드포인트';

  @override
  String get agentApiKeyCustomCodexHint => 'OpenAI Responses API 호환 엔드포인트';

  @override
  String get agentApiKeyUrlInvalid => '주소는 https://로 시작해야 하며, 계정 정보·쿼리 매개변수·키는 포함할 수 없어요';

  @override
  String get agentApiKeyMissing => 'API 키를 입력해 주세요';

  @override
  String get agentApiKeyInvalid => '키에는 공백이나 비 ASCII 문자를 포함할 수 없어요';

  @override
  String get agentApiKeyStaysOnHost => '호스트에만 저장되며 저장 후에는 다시 표시되지 않아요';

  @override
  String agentApiKeyReplaces(String tail) {
    return '저장된 키($tail)를 대체해요';
  }

  @override
  String get agentApiKeyModel => '모델 (선택)';

  @override
  String get agentApiKeyModelHint => '비워 두면 제공업체의 기본 모델을 사용해요';

  @override
  String get agentApiKeySaving => '저장하는 중…';

  @override
  String agentApiKeySaveFailed(String reason) {
    return '저장하지 못했어요: $reason';
  }

  @override
  String get agentBackendGroup => '에이전트 엔진';

  @override
  String get agentBackendDsh => 'DSH';

  @override
  String get agentBackendDshSubtitle => 'DSH Go 기본 내장';

  @override
  String get agentBackendDetecting => '이 호스트에서 에이전트를 찾는 중…';

  @override
  String get agentBackendReady => '사용 가능';

  @override
  String get agentBackendNeedsLogin => '로그인 필요';

  @override
  String get agentBackendNotInstalled => '미설치';

  @override
  String get agentBackendInstallComponent => '탭하여 구성 요소 설치';

  @override
  String get agentBackendInstalling => '설치하는 중…';

  @override
  String agentBackendInstallFailed(String detail) {
    return '설치 실패: $detail';
  }

  @override
  String agentBackendInstalled(String name) {
    return '$name 준비 완료';
  }

  @override
  String get agentBackendStale => '버전 오래됨';

  @override
  String get agentBackendAcp => 'ACP';

  @override
  String agentBackendHowToInstall(String name) {
    return '이 호스트에 $name 설치';
  }

  @override
  String agentBackendLoginHint(String name) {
    return '$name에 아직 로그인되지 않았어요. 호스트에서 한 번 실행해 로그인하거나 채팅을 시작한 뒤 안내에 따라 로그인하세요.';
  }

  @override
  String get agentBackendBusy => '이전 메시지를 아직 처리하고 있어요. 완료된 뒤에 다시 보내 주세요';

  @override
  String get agentBackendOffline => '호스트와 연결이 끊겼어요. 다시 연결하는 중이에요';

  @override
  String agentBackendStarting(String name) {
    return '$name 시작하는 중…';
  }

  @override
  String get agentBackendRunning => '실행 중';

  @override
  String agentBackendPlaceholder(String name) {
    return '$name에게 메시지 보내기…';
  }

  @override
  String agentBackendEmptyHint(String name) {
    return '이 채팅은 호스트에서 $name(으)로 실행돼요. 이 화면을 나가도 작업이 계속 진행돼요.';
  }

  @override
  String get agentBackendHistory => '이전 세션';

  @override
  String agentBackendHistoryTitle(String name) {
    return '$name 이전 세션';
  }

  @override
  String get agentBackendHistoryEmpty => '이어서 진행할 세션이 아직 없어요';

  @override
  String get agentBackendHistoryFailed => '이전 세션을 불러오지 못했어요';

  @override
  String get agentBackendDetectFailed => '확인에 실패했어요. 탭하여 다시 시도하세요';

  @override
  String get agentBackendMore => '더 많은 에이전트';

  @override
  String get agentBackendUseAnyway => '그래도 사용';

  @override
  String get agentOpenTooMany => '호스트에서 동시에 실행할 수 있는 에이전트 세션이 가득 찼어요. 먼저 하나를 종료해 주세요';

  @override
  String agentOpenNotInstalled(String name) {
    return '호스트에 $name(이)가 아직 설치되지 않았어요. 설치한 뒤 다시 시도해 주세요';
  }

  @override
  String agentOpenSignIn(String name) {
    return '$name에 아직 로그인되지 않았어요. 로그인한 뒤 다시 시도해 주세요';
  }

  @override
  String get agentOpenTimeout => '호스트 응답이 없어요. 잠시 후 다시 시도해 주세요';

  @override
  String get agentSubmitUnsure => '이 메시지가 정상적으로 전송되었는지 확실하지 않아요. 채팅 목록을 확인한 뒤 없을 때만 다시 보내 주세요';

  @override
  String get agentProvidersNone => '아직 연결된 모델 서비스가 없어요';

  @override
  String agentProvidersReadyCount(int count) {
    return '서비스 $count개 연결됨';
  }

  @override
  String get agentProvidersConnected => '연결됨';

  @override
  String get agentProvidersAccounts => '계정으로 로그인';

  @override
  String get agentProvidersPlan => '이미 구독 중인 플랜을 사용하며 별도 종량제 요금이 청구되지 않아요';

  @override
  String get agentProvidersKeys => 'API 키 사용';

  @override
  String agentProvidersAll(int count) {
    return '전체 제공업체 ($count)';
  }

  @override
  String get agentProvidersCustom => '사용자 지정 엔드포인트';

  @override
  String get agentProvidersCustomHint => 'OpenAI 또는 Anthropic API 호환 서비스의 URL과 키를 입력하세요';

  @override
  String get agentProvidersNote => '로그인 정보와 키는 호스트에 저장되며 새 채팅부터 적용돼요';

  @override
  String get agentProvidersViaAccount => '계정';

  @override
  String get agentProvidersViaHost => '호스트에서 설정됨';

  @override
  String agentProvidersFromHost(String source) {
    return '호스트의 $source에서 가져옴';
  }

  @override
  String agentProvidersDisconnectTitle(String name) {
    return '$name 연결을 해제할까요?';
  }

  @override
  String get agentProvidersDisconnectBody => '호스트에 저장된 로그인 정보나 키가 삭제돼요.';

  @override
  String agentProvidersUnavailable(String name) {
    return '$name의 로그인 정보를 읽을 수 없어요. 먼저 에이전트 페이지에서 설치하거나 업데이트해 주세요';
  }

  @override
  String agentProviderLoginTitle(String name) {
    return '$name 연결';
  }

  @override
  String get agentProviderStarting => '준비하는 중…';

  @override
  String get agentProviderWorking => '처리하는 중…';

  @override
  String get agentProviderOpen => '로그인 페이지 열기';

  @override
  String get agentProviderDeviceHint => '로그인 페이지를 열고 이 코드를 입력하세요';

  @override
  String get agentProviderBrowserHint => '브라우저에서 로그인을 마친 뒤 여기로 돌아오세요';

  @override
  String get agentProviderPasteHint => '로그인을 마친 뒤 브라우저 주소창의 URL이나 페이지에 표시된 코드를 여기에 붙여넣으세요';

  @override
  String agentProviderDone(String name) {
    return '$name 연결됨';
  }

  @override
  String get agentProviderFailed => '연결하지 못했어요';

  @override
  String get agentEndpointsTitle => '사용자 지정 엔드포인트';

  @override
  String get agentEndpointsSaved => '저장된 엔드포인트';

  @override
  String get agentEndpointsAdd => '엔드포인트 추가';

  @override
  String get agentEndpointsEdit => '엔드포인트 편집';

  @override
  String get agentEndpointsHint => 'OpenAI 또는 Anthropic API 호환 서비스의 URL, 키, 모델 이름을 입력하세요';

  @override
  String get agentEndpointsNote => '저장하면 새 채팅의 모델 목록에 해당 모델이 표시돼요';

  @override
  String get agentEndpointName => '이름';

  @override
  String get agentEndpointProtocol => 'API 유형';

  @override
  String get agentEndpointModels => '모델';

  @override
  String get agentEndpointModelsHint => '제공업체 문서에 안내된 모델 이름이에요. 여러 개는 쉼표로 구분하세요';

  @override
  String get agentEndpointModelsMissing => '모델 이름을 하나 이상 입력해 주세요';

  @override
  String agentEndpointSaved(String name) {
    return '$name 저장됨';
  }

  @override
  String get modelChannelsTitle => '모델 채널';

  @override
  String get modelChannelsSubtitle => '키를 한 번만 입력하면 지원하는 모든 에이전트에서 함께 쓸 수 있어요';

  @override
  String modelChannelsOf(String name) {
    return '$name 모델 채널';
  }

  @override
  String get modelChannelsOneHint => '새 채팅에 계정 또는 아래 채널 중 하나를 사용해요';

  @override
  String get modelChannelsManyHint => '여러 채널을 동시에 연결하고 채팅에서 모델을 선택할 수 있어요';

  @override
  String get modelChannelsKeys => 'API 채널';

  @override
  String get modelChannelsAdd => '채널 추가';

  @override
  String get modelChannelsAddHint => '제공업체의 키 또는 직접 설정한 엔드포인트와 키를 입력하세요';

  @override
  String get modelChannelsUnused => '아직 사용하는 에이전트가 없어요';

  @override
  String get modelChannelsAccounts => '에이전트별 연결 경로';

  @override
  String get modelChannelsAccountsNote => '계정 로그인은 각 에이전트 전용이라 공유할 수 없어요. 탭하여 로그인하거나 채널을 전환하세요.';

  @override
  String get modelChannelsAccount => '계정 로그인';

  @override
  String get modelChannelsAll => '전체 채널 관리';

  @override
  String get modelChannelsDshHint => 'DSH 자체 채널 및 구독';

  @override
  String modelChannelsRunsOn(String name) {
    return '$name 채널 사용';
  }

  @override
  String modelChannelsCount(int count) {
    return '채널 $count개';
  }

  @override
  String get modelChannelsLoadFailed => '모델 채널을 불러오지 못했어요';

  @override
  String get modelChannelsUnsupported => '이 호스트는 아직 모델 채널을 지원하지 않아요. 먼저 호스트를 업데이트해 주세요';

  @override
  String get modelChannelAddresses => '주소';

  @override
  String get modelChannelOfficial => '공식 주소';

  @override
  String get modelChannelGeminiUrlHint => '비워 두면 Google 공식 주소를 사용해요';

  @override
  String modelChannelKeyKeep(String tail) {
    return '비워 두면 현재 키($tail)를 유지해요. 새 키를 입력하면 사용 중인 모든 에이전트에 동기화돼요';
  }

  @override
  String get modelChannelUsers => '적용 대상';

  @override
  String get modelChannelNoUsers => '현재 입력한 설정으로 이 채널을 사용할 수 있는 에이전트가 아직 없어요';

  @override
  String get modelChannelSwitches => '켜면 이 에이전트의 새 채팅이 이 채널을 사용해요';

  @override
  String get modelChannelDshNote => 'DSH는 키를 별도로 보관해요. 켜려면 먼저 위에서 이 키를 다시 입력해 주세요';

  @override
  String get modelChannelDshNeedsKey => 'DSH에서 사용하려면 이 키를 다시 입력해 주세요';

  @override
  String modelChannelGiveFailed(String names) {
    return '채널을 저장했지만 $names에 적용하지 못했어요';
  }

  @override
  String get modelChannelModelsWait => '주소와 키를 입력하면 자동으로 불러와요';

  @override
  String modelChannelModelsFound(int count) {
    return '모델 $count개를 찾았어요. \'선택\'을 눌러 사용할 모델을 고르세요';
  }

  @override
  String get modelChannelModelsChoose => '선택';

  @override
  String modelChannelModelsUse(int count) {
    return '이 $count개 사용';
  }

  @override
  String get modelChannelModelsDefaultHint => '강조 표시된 항목이 기본 모델이에요. 다른 모델을 탭해 변경할 수 있어요';

  @override
  String modelChannelModelsManual(String reason) {
    return '모델 목록을 자동으로 불러오지 못했어요 ($reason). 모델 이름을 쉼표로 구분해 직접 입력할 수 있어요';
  }

  @override
  String get modelChannelModelsPick => '사용할 모델을 선택하세요';

  @override
  String get modelChannelRemove => '채널 삭제';

  @override
  String get modelChannelRemoveBody => '이 채널을 사용 중인 모든 에이전트에서도 해제되며, 각 에이전트는 계정 로그인으로 돌아가요.';

  @override
  String get agentSettingsChannels => '모델 채널';

  @override
  String get agentOpenGone => '이 세션이 호스트에 더 이상 없어요. 새 채팅을 시작해 주세요';

  @override
  String get agentSessionEnded => '이 세션이 호스트에서 중지됐어요. 메시지를 보내면 이어서 계속할 수 있어요';

  @override
  String get agentOpeningSession => '세션을 여는 중';

  @override
  String get agentAsleep => '절전 중';

  @override
  String get agentWaking => '깨우는 중';

  @override
  String agentLoginTitle(String name) {
    return '$name 로그인';
  }

  @override
  String get agentLoginChecking => '로그인 상태를 확인하는 중…';

  @override
  String agentLoginSignedIn(String name) {
    return '$name 계정이 이 호스트에 로그인되어 있어요';
  }

  @override
  String get agentLoginStarting => '로그인 코드를 가져오는 중…';

  @override
  String get agentLoginEnterCode => '브라우저에서 로그인한 뒤 이 코드를 입력하세요';

  @override
  String get agentLoginTapToCopy => '탭하여 복사';

  @override
  String get agentLoginOpenPage => '로그인 페이지 열기';

  @override
  String agentLoginOnHost(String name) {
    return '$name 로그인은 호스트에서 진행해야 해요. 호스트 터미널에서 이 명령어를 실행하세요.';
  }

  @override
  String get agentLoginBusy => '다른 로그인이 아직 진행 중이에요';

  @override
  String get agentLoginExpired => '로그인 코드가 만료됐어요. 다시 시도해 주세요';

  @override
  String get agentLoginFailed => '로그인을 완료하지 못했어요';

  @override
  String get agentBackendChecking => '확인 중…';

  @override
  String get agentBackendBroken => '감지 오류';

  @override
  String get agentBackendNeedsComponent => 'CLI 감지됨 · 구성 요소 필요';

  @override
  String get agentScanRescan => '다시 스캔';

  @override
  String get agentScanRescanning => '스캔 중…';

  @override
  String get agentScanCliGroup => 'CLI 및 경로';

  @override
  String get agentScanExecutablePath => '실행 파일 경로';

  @override
  String get agentScanSourceOverride => '사용자 지정 경로';

  @override
  String get agentScanSourceEnv => '환경 변수';

  @override
  String get agentScanSourceNative => '공식 설치';

  @override
  String get agentScanOffPathTag => 'PATH 외부';

  @override
  String get agentScanOffPathHint => '터미널 PATH 밖의 일반 도구 폴더에서 찾았습니다. DSH Go에서는 바로 실행할 수 있습니다.';

  @override
  String agentScanNeedsComponentHint(String name) {
    return '$name CLI가 감지되었습니다. 실행 구성 요소를 설치하면 DSH Go에서 바로 사용할 수 있습니다.';
  }

  @override
  String get agentScanInstallComponent => '구성 요소 설치';

  @override
  String get agentScanBrokenFallback => '실행 파일은 찾았지만 확인에 실패했습니다. 다시 스캔하거나 아래에서 경로를 직접 지정해 보세요.';

  @override
  String get agentScanCustomPath => '사용자 지정 CLI 경로';

  @override
  String get agentScanAutoDetect => '자동 감지';

  @override
  String get agentScanCustomPathHint => '실행 파일의 전체 경로를 입력하세요. 비워 두면 자동 감지로 돌아갑니다.';

  @override
  String get agentScanBrowseFile => '파일 선택';

  @override
  String get agentScanSaveAndCheck => '저장 후 확인';

  @override
  String get agentScanResetAuto => '자동 감지로 복원';

  @override
  String get agentScanPathSaved => 'CLI 경로를 업데이트했습니다';

  @override
  String get agentScanPathReset => '자동 감지로 복원했습니다';

  @override
  String get agentScanManualConfig => '엔진 경로 수동 설정';

  @override
  String get agentScanManualConfigHint => '이 호스트에서 Claude, Codex 등의 실행 파일 경로를 직접 지정해요';

  @override
  String get agentWslTitle => 'WSL 환경';

  @override
  String get agentWslScanToggle => 'WSL의 CLI 스캔';

  @override
  String get agentWslNoAutoWake => '실행 중인 배포판만 스캔합니다. 절전 중인 배포판은 마지막 스냅샷만 표시하며 자동으로 깨우지 않습니다.';

  @override
  String get agentWslRunning => '실행 중';

  @override
  String get agentWslAsleep => '절전 중 · 캐시';

  @override
  String get agentWslNoClis => '발견된 Agent CLI 없음';

  @override
  String get agentWslNoDistros => '스캔할 WSL 배포판이 없습니다';

  @override
  String get agentWslFoundIn => 'WSL에서 발견됨';

  @override
  String agentWslToggleFailed(String detail) {
    return '변경 실패: $detail';
  }

  @override
  String get agentStartupTitle => '기본 시작 에이전트';

  @override
  String get agentStartupSubtitle => '앱 시작 시 바로 열 엔진';

  @override
  String get agentStartupNote => '호스트별로 저장되며, 채팅을 전환하거나 기록을 열어도 덮어쓰지 않습니다.';

  @override
  String get agentStartupLastUsed => '이전 사용 유지';

  @override
  String get agentStartupLastUsedSubtitle => '마지막으로 사용한 엔진으로 시작';

  @override
  String get agentStartupUnavailable => '현재 감지되지 않음';

  @override
  String get channelOfficial => '공식 로그인';

  @override
  String get channelOfficialTitle => '공식 로그인 (OAuth)';

  @override
  String get channelOfficialHint => '에이전트 자체 계정 또는 구독 사용';

  @override
  String get channelOfficialGroup => '공식 로그인';

  @override
  String get channelCustomGroup => '사용자 지정 및 서드파티 채널';

  @override
  String get channelOauthSignedIn => '로그인됨';

  @override
  String get channelOauthMissing => '로그인되지 않음';

  @override
  String get channelOauthUnknown => '상태 알 수 없음';

  @override
  String get channelInUse => '사용 중';

  @override
  String get channelTransportGateway => '게이트웨이';

  @override
  String get channelTransportGatewayLong => '로컬 게이트웨이 (권장)';

  @override
  String get channelTransportDirect => '직접 연결';

  @override
  String get channelTransportGatewayHint => '호스트 로컬 게이트웨이를 통해 전달해요. 프로토콜 간 변환, 재시작 없는 전환, 장애 조치를 지원해요';

  @override
  String get channelTransportDirectHint => '주소와 키를 에이전트 설정에 직접 기록해요. 프로토콜이 일치하는 에이전트만 사용할 수 있으며 전환 시 세션 재시작이 필요해요';

  @override
  String get channelTranslated => '프로토콜 변환';

  @override
  String get channelTranslatedNote => '로컬 게이트웨이에서 변환됨';

  @override
  String get channelActions => '더 보기';

  @override
  String get channelEdit => '편집';

  @override
  String get channelProbe => '속도 테스트';

  @override
  String get channelProbeHint => '현재 연결 여부와 응답 속도를 확인해요';

  @override
  String get channelProbeTitle => '연결 테스트';

  @override
  String get channelProbeRun => '테스트';

  @override
  String get channelProbeIdle => '저장하기 전에 연결되는지 먼저 테스트해 보세요';

  @override
  String get channelProbing => '연결하는 중…';

  @override
  String get channelProbeOk => '연결 정상';

  @override
  String get channelProbeChat => '채팅 응답 확인';

  @override
  String channelProbeModels(int count) {
    return '/models에서 모델 $count개를 반환했어요';
  }

  @override
  String get channelProbeFailed => '연결하지 못했어요';

  @override
  String channelAddForAgent(String agent) {
    return '제공업체나 릴레이의 키를 입력해 $agent에 새 경로를 추가하세요';
  }

  @override
  String get channelAgentNote => '게이트웨이 채널은 전환 후 다음 메시지부터 바로 적용돼요. 직접 연결이나 공식 로그인에서 전환할 때는 실행 중인 세션을 재시작해야 해요.';

  @override
  String get channelAgentSubtitle => '공식 로그인 또는 아래 채널을 탭해 바로 전환하세요';

  @override
  String get channelAllView => '전체 채널';

  @override
  String get channelAccountsNote => '공식 로그인은 각 에이전트 전용이라 공유할 수 없어요. 에이전트를 탭해 모든 옵션을 확인하세요.';

  @override
  String channelProtocolCount(int count) {
    return '프로토콜 $count개';
  }

  @override
  String get channelGateway => '로컬 게이트웨이';

  @override
  String get channelGatewayOff => '실행 중이 아님 · 게이트웨이 채널을 쓰는 에이전트가 있으면 자동으로 시작돼요';

  @override
  String channelGatewayRoutes(int count) {
    return '라우트 $count개';
  }

  @override
  String channelGatewayTranslated(int count) {
    return '프로토콜 변환 $count건';
  }

  @override
  String channelGatewayFailovers(int count) {
    return '장애 조치 $count회';
  }

  @override
  String channelGatewayRequests(int count) {
    return '요청 $count회';
  }

  @override
  String get channelGatewayIdle => '아직 게이트웨이를 거친 에이전트가 없어요';

  @override
  String channelSwitchedHot(String name) {
    return '$name 채널로 전환했어요. 다음 메시지부터 적용돼요';
  }

  @override
  String channelSwitchedNewChats(String name) {
    return '$name 채널로 전환했어요. 새 채팅부터 적용돼요';
  }

  @override
  String get channelRestartTitle => '실행 중인 세션이 이전 경로를 사용 중이에요';

  @override
  String channelRestartBody(String agent, String name) {
    return '$agent에서 실행 중인 세션이 있어요. 지금 재시작하면 대화 기록과 작업 폴더를 유지한 채 \'$name\' 채널로 전환돼요. 새 채팅에만 적용할 수도 있어요.';
  }

  @override
  String get channelRestartLater => '새 채팅에만 적용';

  @override
  String get channelRestartNow => '현재 세션 지금 재시작';

  @override
  String channelRestarted(String name) {
    return '세션을 재시작해 $name 채널로 전환했어요';
  }

  @override
  String get channelSavedRestartHint => '채널을 저장했어요. 실행 중인 세션은 재시작 후 적용돼요';

  @override
  String get channelSheetTitle => '채널 전환';

  @override
  String channelSheetTitleOf(String agent) {
    return '$agent 연결 채널';
  }

  @override
  String get channelManage => '채널 관리 및 추가';

  @override
  String get channelCurrent => '현재 채널';

  @override
  String channelCurrentLabel(String label) {
    return '현재 채널: $label, 탭하여 전환';
  }

  @override
  String get channelSlashLabel => '채널 전환';

  @override
  String get channelSlashHint => '공식 로그인과 사용자 지정 채널 간 전환';

  @override
  String get channelSignInRow => '사용자 지정 채널 / API 키';

  @override
  String get channelSignInRowHint => '서드파티 릴레이, 통합 제공업체 또는 개인 키를 공식 로그인과 언제든 전환할 수 있어요';

  @override
  String get channelPreset => '빠른 프리셋';

  @override
  String get channelPresetHint => '한 번 탭하면 주소와 모델이 채워지며 모든 항목은 자유롭게 수정할 수 있어요';

  @override
  String get channelNote => '메모 (선택)';

  @override
  String get channelNoteHint => '예: 회사 계정, 종량제';

  @override
  String get channelEndpoints => '엔드포인트 주소';

  @override
  String channelEndpointOf(String protocol) {
    return '$protocol 엔드포인트';
  }

  @override
  String get channelEndpointAdd => '다른 프로토콜 주소 추가';

  @override
  String get channelEndpointAddHint => '통합 릴레이는 여러 프로토콜을 동시에 설정해 하나의 키를 여러 에이전트에서 공유할 수 있어요';

  @override
  String get channelModelsHint => '\'모델 가져오기\'를 눌러 제공업체에서 불러오거나 아래에서 직접 추가하세요';

  @override
  String get channelModelsFetch => '모델 가져오기';

  @override
  String get channelModelsEmpty => '아직 모델이 없어요';

  @override
  String get channelModelTypeHint => '모델 이름을 입력하고 Enter를 눌러 추가';

  @override
  String get channelModelAdd => '모델 추가';

  @override
  String get channelModelsMissing => '모델을 하나 이상 불러오거나 직접 추가해 주세요';

  @override
  String get channelNeedsAddressAndKey => '먼저 엔드포인트 주소와 키를 입력해 주세요';

  @override
  String get channelAdvanced => '고급 설정';

  @override
  String get channelAdvancedHint => '연결 방식, 모델 등급, 인증 헤더, 장애 조치, 요청 헤더';

  @override
  String get channelTransport => '연결 방식';

  @override
  String get channelSlots => '모델 등급 (Claude Code)';

  @override
  String get channelSlotsHint => 'Claude Code가 등급별로 요청할 때 사용할 모델이에요. 비워 두면 기본 모델을 사용해요';

  @override
  String get channelSlotSubagent => '서브 에이전트';

  @override
  String get channelSlotFast => '빠른 모델';

  @override
  String get channelOauthFromFile => '로컬 자격 증명 파일로 로그인됨';

  @override
  String get channelOauthFromEnv => '환경 변수의 로그인 토큰 사용';

  @override
  String get channelOauthFromKeychain => '시스템 키체인의 자격 증명 사용';

  @override
  String get channelOauthFromCli => 'CLI에서 보고한 로그인 상태 사용';

  @override
  String get channelKeyLost => '호스트에서 이 채널의 키를 찾지 못했어요. 다시 입력해 주세요';

  @override
  String get channelKeyLostShort => 'API 키 없음';

  @override
  String get channelAuthHeader => '인증 헤더';

  @override
  String get channelAuthAuto => '자동';

  @override
  String get channelFallback => '장애 조치 백업';

  @override
  String channelFallbackHint(int count) {
    return '이 채널에 연결할 수 없을 때 게이트웨이가 순서대로 시도해요 (최대 $count개)';
  }

  @override
  String get channelHeaders => '사용자 지정 헤더';

  @override
  String get channelHeadersHint => '모든 요청과 함께 제공업체로 전송돼요';

  @override
  String get channelExtraEnv => '추가 환경 변수';

  @override
  String get channelExtraEnvHint => '사용자 지정 ACP 또는 CLI 에이전트 시작 시 함께 전달돼요';

  @override
  String get channelPairAdd => '추가';

  @override
  String get channelPairValue => '값';

  @override
  String get channelUsers => '적용할 에이전트';

  @override
  String get channelUsersNote => '켜 둔 에이전트의 새 채팅이 이 채널을 사용해요. 게이트웨이를 거치면 프로토콜이 다른 에이전트도 사용할 수 있어요.';

  @override
  String get agentSendSteer => '개입 중';

  @override
  String get agentQueued => '대기열에 추가됨';

  @override
  String agentCompactedTokens(int before, int after) {
    return '압축됨: $before → $after 토큰';
  }

  @override
  String get agentPlansTitle => '계획';

  @override
  String get agentPlanOpen => '승인 대기 중';

  @override
  String get agentRelaysTitle => '에이전트 간 메시지';

  @override
  String get agentRelayMain => '메인 에이전트';

  @override
  String get agentRelaySent => '전송됨';

  @override
  String get agentRelayDelivered => '전달됨';

  @override
  String get agentRelayHeld => '보류 중';

  @override
  String get agentRelayRefused => '거부됨';

  @override
  String get agentRelayExpired => '만료됨';

  @override
  String get agentGoalPause => '일시 정지';

  @override
  String get agentLaneEarlier => '이전 내용';

  @override
  String get agentMcpReconnect => '다시 연결';

  @override
  String get agentMcpEnable => '켜기';

  @override
  String get agentMcpDisable => '끄기';

  @override
  String agentMcpActionFailed(String reason) {
    return '완료하지 못했어요: $reason';
  }

  @override
  String get agentContextTools => '도구';

  @override
  String get agentContextDetail => '자세히 보기';

  @override
  String agentContextMore(int count) {
    return '외 $count개';
  }

  @override
  String get agentRunningHintQueue => '작업 중 · 전송하면 대기열에 추가돼요';

  @override
  String get agentRunningHintInterrupt => '작업 중 · 전송하면 중단돼요';

  @override
  String get agentRunningHintBusy => '작업 중 · 전송 버튼을 길게 눌러 중단하세요';

  @override
  String get agentPlanReviewTitle => '계획 검토 대기 중';

  @override
  String get agentPlanReviewExpand => '전체 계획 펼치기';

  @override
  String get agentPlanReviewCollapse => '접기';

  @override
  String get agentPlanReviewNoteHint => '수정하고 싶은 내용 (선택)';

  @override
  String get agentPlanReviewSendNote => '계속 계획하기';

  @override
  String get agentAuthTitle => '로그인 필요';

  @override
  String get agentAuthOpenLink => '로그인 페이지 열기';

  @override
  String get agentAuthInputHint => '여기에 붙여넣기';

  @override
  String get agentAuthSubmit => '제출';

  @override
  String get agentLaneTitle => '서브 에이전트';

  @override
  String get agentLaneRunning => '진행 중';

  @override
  String get agentLaneDone => '완료됨';

  @override
  String get agentLaneFailed => '실패';

  @override
  String get agentLaneCancelled => '중지됨';

  @override
  String get agentLaneUnknown => '시작 대기 중';

  @override
  String agentLaneTools(int count) {
    return '도구 $count회 사용';
  }

  @override
  String agentLaneTokens(int count) {
    return '$count 토큰';
  }

  @override
  String get agentSlashNewHint => '새 대화를 시작해요. 기존 대화는 호스트에 남아요';

  @override
  String get agentSlashLoginHint => '이 에이전트의 계정에 로그인해요';

  @override
  String get agentSlashClearLabel => '비우기';

  @override
  String get agentSlashLoginLabel => '로그인';

  @override
  String get agentSlashModeHint => '이 에이전트의 작업 모드를 전환해요';

  @override
  String get agentSlashInitLabel => '초기화';

  @override
  String get agentSlashInitHint => '에이전트가 프로젝트를 읽고 자체 안내 문서를 작성해요';

  @override
  String get agentSlashContextLabel => '컨텍스트';

  @override
  String get agentSlashContextHint => '컨텍스트 사용량 확인';

  @override
  String get agentHandoffTitle => '다른 에이전트로 이어서 작업';

  @override
  String get agentHandoffIntro => '작업을 넘겨받을 에이전트를 선택하세요. 전달할 내용을 먼저 보여 드리며 확인 전까지는 전송되지 않아요.';

  @override
  String get agentHandoffNone => '이 호스트에서 사용할 수 있는 다른 에이전트가 아직 없어요.';

  @override
  String agentHandoffTo(String name) {
    return '$name에게 넘기기';
  }

  @override
  String get agentHandoffPreview => '새 채팅 입력창의 첫 메시지로 들어가요. 필요하면 수정한 뒤 전송하세요.';

  @override
  String agentHandoffStart(String name) {
    return '$name에서 시작';
  }

  @override
  String get agentHandoffBack => '다른 에이전트 선택';

  @override
  String get agentHandoffFailed => '이번 세션 기록을 불러오지 못했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String agentHandoffLead(String source) {
    return '이전 세션($source)에서 진행하던 작업을 이어서 해 주세요. 해당 세션에 기록된 원문은 다음과 같아요:';
  }

  @override
  String get agentHandoffGoal => '목표: ';

  @override
  String get agentHandoffAsked => '요청한 내용:';

  @override
  String get agentHandoffDone => '완료된 항목:';

  @override
  String get agentHandoffTodo => '남은 항목:';

  @override
  String get agentHandoffFiles => '수정한 파일:';

  @override
  String get agentHandoffChecks => '실행한 명령어:';

  @override
  String agentHandoffExit(int code) {
    return '종료 코드 $code';
  }

  @override
  String get agentHandoffAsk => '먼저 현재 상태를 확인하고 어떻게 이어서 진행할지 알려 주세요.';

  @override
  String get agentAlreadyAllowed => '이미 다른 기기에서 허용했어요';

  @override
  String get agentAlreadyRefused => '이미 다른 기기에서 거부했어요';

  @override
  String get agentControlModel => '모델';

  @override
  String get agentControlMode => '권한 모드';

  @override
  String agentControlModeSemantics(String mode) {
    return '권한 모드: $mode';
  }

  @override
  String get agentControlModeDefault => '파일 수정이나 명령어 실행 전에 먼저 확인해요';

  @override
  String get agentControlModeAcceptEdits => '파일 수정은 바로 수락하고 그 외 작업은 확인해요';

  @override
  String get agentControlModePlan => '읽기 전용으로 계획을 먼저 제시하고 동의한 뒤 실행해요';

  @override
  String get agentControlModeAuto => '안전한 작업은 스스로 판단해 실행하고 불확실할 때만 확인해요';

  @override
  String get agentControlModeDontAsk => '사전에 허용되지 않은 작업은 묻지 않고 모두 거부해요';

  @override
  String get agentControlModeBypass => '모든 권한 확인을 건너뛰어요. 주의해서 사용하세요';

  @override
  String get agentControlModeReadOnly => '파일 읽기만 가능하며 명령어 실행과 수정은 승인이 필요해요';

  @override
  String get agentControlModeWorkspace => '워크스페이스 수정은 가능하며 외부 접근이나 네트워크 연결 시 확인해요';

  @override
  String get agentControlModeFullAccess => '샌드박스 제한과 승인 요청 없이 실행해요. 주의해서 사용하세요';

  @override
  String get agentControlModeCodexPlan => '현재 권한을 유지한 채 먼저 조사하고 계획을 세워요';

  @override
  String get agentControlModeCustom => '설정 파일의 샌드박스 및 승인 설정을 따라요';

  @override
  String get agentControlModeCodexPhone => '휴대폰에는 샌드박스가 없어 명령어 실행 시 계속 확인해요. 확인을 건너뛰려면 \'전체 접근\'을 선택하세요';

  @override
  String get agentControlModeAsleepHint => '현재 채팅이 절전 상태예요. 변경 사항은 이 채팅이 깨어날 때 적용돼요';

  @override
  String get agentControlModeSyntheticNote => '현재 호스트에서 도구 권한을 자동 승인하고 있어요. 질문과 계획 검토는 여전히 직접 확인해요.';

  @override
  String get agentControlModeResetBypass => '권한 건너뛰기 끄기';

  @override
  String get agentControlCompact => '컨텍스트 압축';

  @override
  String get agentControlCompactHint => '이전 대화를 요약해 공간을 확보해요';

  @override
  String get agentControlCompactTitle => '컨텍스트를 압축할까요?';

  @override
  String get agentControlCompactBody => '이전 메시지가 요약본으로 대체되며 이후 모델은 이 요약만 보게 돼요.';

  @override
  String get agentControlCompactConfirm => '압축';

  @override
  String get agentControlCompacting => '컨텍스트를 압축하는 중…';

  @override
  String get agentControlLimits => '사용량 제한';

  @override
  String get agentControlWindowFiveHour => '5시간';

  @override
  String get agentControlWindowWeekly => '7일';

  @override
  String get agentControlWindowWeeklyOpus => '7일 · Opus';

  @override
  String get agentControlWindowWeeklySonnet => '7일 · Sonnet';

  @override
  String agentControlLimitResets(String time) {
    return '$time에 초기화';
  }

  @override
  String agentControlLimitUsed(String window, String percent) {
    return '$window 할당량 $percent 사용';
  }

  @override
  String agentControlLimitReached(String window) {
    return '$window 할당량을 모두 사용했어요';
  }

  @override
  String get agentControlCost => '이번 세션 비용';

  @override
  String get agentControlAccount => '계정';

  @override
  String get agentControlAccountLoading => '계정 정보를 불러오는 중…';

  @override
  String get agentControlAccountUnavailable => '계정 정보를 불러올 수 없어요';

  @override
  String get agentControlAccountOrganization => '조직';

  @override
  String get agentControlAccountPlan => '플랜';

  @override
  String get agentControlAccountProvider => '제공업체';

  @override
  String get agentControlAccountSignIn => '로그인 방식';

  @override
  String get agentControlAccountApiKey => 'API 키 출처';

  @override
  String agentControlInit(String file) {
    return '$file 생성';
  }

  @override
  String get agentControlTasks => '백그라운드 작업';

  @override
  String agentControlTasksRunning(int count) {
    return '백그라운드 작업 $count개 실행 중';
  }

  @override
  String agentControlTasksEnded(int count) {
    return '백그라운드 작업 $count개 완료';
  }

  @override
  String get agentControlTaskPending => '대기 중';

  @override
  String agentControlGoalBudget(String used, String budget) {
    return '$used / $budget 토큰 사용';
  }

  @override
  String get agentControlQueuedDropped => '전송되지 않음';

  @override
  String get agentControlResend => '다시 보내기';

  @override
  String get agentAccountViaKey => 'API 키';

  @override
  String agentAccountViaKeyNamed(String name) {
    return 'API 키 · $name';
  }

  @override
  String get agentAccountViaAccount => '계정 로그인';

  @override
  String get agentContextSystemPrompt => '시스템 프롬프트';

  @override
  String get agentContextSystemTools => '시스템 도구';

  @override
  String get agentContextMcpTools => 'MCP 도구';

  @override
  String get agentContextCustomAgents => '사용자 지정 에이전트';

  @override
  String get agentContextMemoryFiles => '메모리 파일';

  @override
  String get agentContextSkills => '스킬';

  @override
  String get agentContextMessages => '메시지';

  @override
  String get agentContextAutocompact => '자동 압축 여유 공간';

  @override
  String get agentContextFree => '남은 공간';

  @override
  String agentContextDeferred(String name) {
    return '$name (필요 시 로드)';
  }

  @override
  String get agentModelDefault => '기본 모델';

  @override
  String agentModelLater(String name) {
    return '$name와(과) 한 번 대화하고 나면 사용 가능한 모델과 사고 깊이가 여기에 표시돼요. 그전까지는 새 채팅에 기본 설정을 사용해요.';
  }

  @override
  String agentModelOwn(String name) {
    return '$name에서는 선택할 모델을 제공하지 않아 자체 설정을 사용해요.';
  }

  @override
  String agentImagesUnsupported(String name) {
    return '$name 채팅에서는 이미지를 보낼 수 없어요';
  }

  @override
  String get agentImagesTooLarge => '이미지가 너무 많거나 용량이 커서 한 번에 보낼 수 없어요. 장수를 줄여서 다시 시도해 주세요';

  @override
  String get agentCustomTitle => '사용자 지정 에이전트';

  @override
  String get agentCustomIntro => 'ACP를 지원하는 CLI 에이전트라면 무엇이든 추가할 수 있어요. 이 호스트에서 실행돼요.';

  @override
  String get agentCustomEmpty => '아직 사용자 지정 에이전트가 없어요';

  @override
  String get agentCustomAdd => '에이전트 추가';

  @override
  String get agentCustomAdding => '추가하는 중…';

  @override
  String get agentCustomLoadFailed => '사용자 지정 에이전트를 불러오지 못했어요';

  @override
  String get agentCustomPresets => '자주 쓰는 항목';

  @override
  String get agentCustomCommand => '명령어';

  @override
  String get agentCustomCommandHelper => '호스트에서 실행되므로 먼저 호스트에 설치해 두세요.';

  @override
  String get agentCustomRuns => '실행할 명령';

  @override
  String get agentCustomCopyCommand => '명령어 복사';

  @override
  String agentCustomRemoveTitle(String name) {
    return '\'$name\' 항목을 삭제할까요?';
  }

  @override
  String get agentCustomRemoveBody => '이 호스트의 에이전트 목록에서만 제외되며 프로그램은 제거되지 않아요.';

  @override
  String agentCustomRemoveFailed(String detail) {
    return '삭제하지 못했어요: $detail';
  }

  @override
  String get agentCustomEntryHint => 'ACP를 지원하는 CLI 에이전트 추가';

  @override
  String get agentHostUse => '이 컴퓨터에서 에이전트 실행';

  @override
  String get agentHostUseHint => 'Claude, Codex 등이 컴퓨터에서 직접 작업하며 휴대폰 연결이 끊겨도 계속 진행해요';

  @override
  String get agentHostTitle => '컴퓨터의 에이전트 서비스';

  @override
  String get agentHostInstalling => '컴퓨터에 설치하는 중…';

  @override
  String get agentHostStarting => '시작하는 중…';

  @override
  String get agentHostStopping => '중지하는 중…';

  @override
  String get agentHostRemoving => '제거하는 중…';

  @override
  String agentHostRunning(String version) {
    return '실행 중 · $version';
  }

  @override
  String get agentHostUpdating => '새 버전이 준비됐어요. 에이전트가 유휴 상태가 되면 전환해요';

  @override
  String agentHostRolledBack(String version) {
    return '새 버전을 시작하지 못해 $version 버전을 계속 사용해요';
  }

  @override
  String get agentHostAutostart => '컴퓨터 시작 시 자동 실행';

  @override
  String get agentHostAutostartHint => '컴퓨터를 재시작하면 자동으로 실행해요';

  @override
  String get agentHostAutostartLogin => '컴퓨터에 로그인할 때 시작하고 로그아웃할 때 중지해요';

  @override
  String get agentHostAutostartUnsupported => '이 컴퓨터에서는 자동 실행을 지원하지 않아요';

  @override
  String get agentHostAutoUpdate => '자동 업데이트';

  @override
  String get agentHostAutoUpdateHint => 'DSH Go를 따라가며 에이전트가 유휴 상태일 때 새 버전으로 전환해요';

  @override
  String get agentHostRemove => '컴퓨터에서 제거';

  @override
  String get agentHostRemoveTitle => '컴퓨터에서 에이전트 서비스를 제거할까요?';

  @override
  String get agentHostRemoveBody => '실행 중인 에이전트가 중지되고 프로그램과 자동 실행 설정이 삭제돼요. 대화 기록, 채널, 설정은 컴퓨터에 남아요.';

  @override
  String get agentHostRemoveAction => '제거';

  @override
  String get agentHostStopTitle => '컴퓨터의 에이전트를 중지할까요?';

  @override
  String get agentHostStopBody => '작업 중인 에이전트가 있어요. 중지하면 이번 턴은 완료되지 않지만 대화 기록은 유지돼요.';

  @override
  String get agentHostStopAction => '중지';

  @override
  String get agentHostNoNode => '컴퓨터에서 Node.js를 찾지 못했어요. 버전 22 이상을 설치한 뒤 다시 시도해 주세요';

  @override
  String agentHostOldNode(String version) {
    return '컴퓨터에 설치된 Node.js는 $version 버전이에요. 22 이상이 필요해요';
  }

  @override
  String get agentHostNoShell => '컴퓨터에서 명령어를 실행할 수 없어요';

  @override
  String get agentHostFailed => '컴퓨터에서 에이전트 서비스를 실행하지 못했어요';

  @override
  String agentHostChangeFailed(String reason) {
    return '변경하지 못했어요: $reason';
  }

  @override
  String get agentInventoryGroup => '확장 기능 및 지침';

  @override
  String get agentInventoryMcp => 'MCP 서버';

  @override
  String get agentInventorySkills => '스킬 및 서브 에이전트';

  @override
  String get agentInventoryInstructions => '지침 파일';

  @override
  String get agentInventoryAll => 'MCP 서버, 스킬 및 지침 파일';

  @override
  String get agentInventoryLater => '대화를 시작한 뒤에 볼 수 있어요';

  @override
  String get agentInventoryUpdateHost => '호스트 업데이트 필요';

  @override
  String get agentInventoryUpdateHostHint => '호스트의 DSH Go를 업데이트하면 볼 수 있어요';

  @override
  String get agentInventoryFailed => '불러오지 못했어요';

  @override
  String agentInventoryCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count개');
    return '$_temp0';
  }

  @override
  String get agentInventoryNone => '없음';

  @override
  String get agentInventoryNoMcp => '연결된 MCP 서버가 없어요';

  @override
  String get agentInventoryNoSkills => '스킬이나 서브 에이전트가 없어요';

  @override
  String get agentInventoryNoInstructions => '지침 파일이 없어요';

  @override
  String agentInventoryNote(String name) {
    return '이번 대화에서 $name(이)가 불러온 항목이에요.';
  }

  @override
  String get agentMcpConnected => '연결됨';

  @override
  String get agentMcpFailed => '연결 실패';

  @override
  String get agentMcpPending => '연결 중';

  @override
  String get agentMcpNeedsAuth => '로그인 필요';

  @override
  String get agentMcpDisabled => '비활성화됨';

  @override
  String agentMcpTools(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '도구 $count개');
    return '$_temp0';
  }

  @override
  String get agentScopeProject => '프로젝트';

  @override
  String get agentScopeUser => '사용자';

  @override
  String get agentScopeLocal => '로컬';

  @override
  String get agentInstructionNew => '아직 없어요. 저장하면 새로 만들어져요';

  @override
  String get agentInstructionPlaceholder => '빌드 방법이나 프로젝트 규칙 등 에이전트에게 전달할 안내를 작성하세요';

  @override
  String get agentInstructionLoadFailed => '이 파일을 읽지 못했어요';

  @override
  String agentInstructionSaveFailed(String error) {
    return '저장하지 못했어요: $error';
  }

  @override
  String get peersToolList => '참여 중인 에이전트 확인';

  @override
  String get peersToolSend => '다른 에이전트에게 메시지 보내기';

  @override
  String get peersToolWait => '응답 기다리기';

  @override
  String get peersToolRead => '대화 보기';

  @override
  String peersAsk(String agent) {
    return '$agent에게 질문';
  }

  @override
  String peersTell(String agent) {
    return '$agent에게 메모 남기기';
  }

  @override
  String get peersReply => '답변';

  @override
  String get peersWithdraw => '질문 취소';

  @override
  String get peersAsks => '질문';

  @override
  String get peersAnswers => '답변';

  @override
  String get peersNotes => '메모 남김';

  @override
  String get peersSilent => '응답 없음';

  @override
  String peersTalk(String agents) {
    return '$agents와(과) 논의';
  }

  @override
  String peersWaiting(String agents) {
    return '$agents의 응답 대기 중';
  }

  @override
  String peersSays(String agent, String text) {
    return '$agent: $text';
  }

  @override
  String peersReplyTo(String agent) {
    return '$agent에게 답변';
  }

  @override
  String peersCut(int count, String agent) {
    final intl.NumberFormat countNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$agent의 대화에 $countString자가 더 있어요';
  }

  @override
  String peersWhole(int count) {
    final intl.NumberFormat countNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '원문 보기 · $countString자';
  }

  @override
  String get peersWorkOpen => '대화방을 만들었어요';

  @override
  String get peersWorkDone => '작업 하나를 완료했어요';

  @override
  String get peersWorkAsk => '결정을 요청했어요';

  @override
  String get peersWorkDrop => '작업을 내려놓았어요';

  @override
  String get peersWorkTake => '작업을 맡았어요';

  @override
  String get peersWorkAdd => '할 일을 정리했어요';

  @override
  String get peersWorkStep => '진행 상황을 보고했어요';

  @override
  String get peersWorkLook => '대화방의 작업을 확인했어요';

  @override
  String get agentSettingsTitle => '에이전트 설정';

  @override
  String get agentSettingsEntryHint => '로그인, API 키 및 새 채팅 기본값';

  @override
  String get agentSettingsSignInGroup => '계정 및 로그인';

  @override
  String get agentSettingsSignIn => '로그인';

  @override
  String get agentSettingsApi => 'API 키 설정';

  @override
  String agentSettingsKeysSaved(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '키 $count개를 저장했어요');
    return '$_temp0';
  }

  @override
  String get agentSettingsDefaults => '새 채팅 기본값';

  @override
  String get agentSettingsDefaultsUnknown => '모델, 사고 깊이 및 권한 모드';

  @override
  String get agentSettingsDefaultsLater => '첫 채팅 이후 선택 가능';

  @override
  String agentSettingsDefaultsHint(String name) {
    return '이후 새로 시작하는 채팅에만 적용돼요. \'기본값\'을 선택하면 $name 자체 설정을 사용해요.';
  }

  @override
  String agentSettingsDefaultChoice(String name) {
    return '$name 자체 설정 사용';
  }

  @override
  String get agentSettingsUpdate => '업데이트';

  @override
  String get agentSettingsUpdateHint => '현재 버전이 너무 오래됐어요. DSH Go가 지원하는 버전으로 업데이트하세요';

  @override
  String get agentSettingsUpdating => '업데이트하는 중…';

  @override
  String get agentSettingsInstall => '설치';

  @override
  String agentSettingsUpdateUnsupported(String name) {
    return '이 호스트에서는 $name 자동 업데이트를 지원하지 않아요';
  }

  @override
  String get agentSettingsGone => '이 호스트에 더 이상 이 에이전트가 없어요';

  @override
  String get agentSettingsUnavailable => '이 호스트에서는 외부 에이전트를 실행할 수 없어요';

  @override
  String get agentSignInAccount => '계정으로 로그인됨';

  @override
  String get agentSignInMissing => '로그인되지 않음';

  @override
  String get agentSignInUnknown => '로그인이 필요할 때 채팅에서 안내해요';

  @override
  String get agentSignInMethods => '로그인 방식';

  @override
  String agentSignInRunOnHost(String command) {
    return '호스트에서 $command 실행';
  }

  @override
  String get agentSignInSwitchAccount => '계정 전환';

  @override
  String get agentSignInSwitchCodex => '현재 계정에서 먼저 로그아웃한 뒤 브라우저에서 새 계정으로 로그인해요';

  @override
  String get agentSignInSwitchTitle => '계정을 전환할까요?';

  @override
  String agentSignInSwitchBody(String name) {
    return '$name에서 현재 계정 로그아웃이 먼저 진행돼요. 새 계정 로그인을 마칠 때까지 호스트에서 사용할 계정이 없어요.';
  }

  @override
  String get agentSignInSwitchConfirm => '전환';

  @override
  String get agentSignInSwitchOnHost => '호스트 터미널에서 이 명령어를 실행해 다른 계정으로 로그인하세요.';

  @override
  String get agentSignInTerminal => '호스트 터미널에서 로그인';

  @override
  String get agentSignInTerminalOnce => '한 번 로그인하면 이후 모든 채팅에서 사용할 수 있어요';

  @override
  String agentSignInTerminalHint(String name) {
    return '$name 로그인은 호스트에서만 가능해요. 호스트 터미널에서 이 명령어를 실행해 안내에 따라 로그인한 뒤 채팅을 시작하세요.';
  }

  @override
  String get agentSignInGoogle => 'Google 계정으로 로그인';

  @override
  String get agentSignInGoogleHint => '브라우저에서 로그인한 뒤 인증 코드를 가져오세요';

  @override
  String get agentSignInGooglePaste => '브라우저에서 로그인한 다음 페이지에 표시된 인증 코드를 복사해 여기로 돌아오세요';

  @override
  String get agentSignInGoogleCode => '인증 코드 또는 콜백 URL';

  @override
  String get agentSignInGoogleReopen => '브라우저 다시 열기';

  @override
  String get agentSignInGoogleCodeInvalid => '인증 코드 형식이 맞지 않아요. 페이지에 표시된 코드를 다시 복사해 시도해 주세요.';

  @override
  String get agentSignInTerminalRun => '호스트 터미널에서 이 명령어를 실행하고 안내에 따라 로그인하세요.';

  @override
  String get agentSignInDetails => '상세 정보';

  @override
  String get agentSignInBackToAccount => '계정 로그인으로 돌아가기';

  @override
  String agentSignInBackToAccountHint(String name) {
    return '새 채팅에 $name 자체 로그인을 사용해요';
  }

  @override
  String get agentSignInUsesAccount => '앞으로 새로 시작하는 채팅은 계정 로그인을 사용해요';

  @override
  String get agentApiKeysSaved => '저장된 키';

  @override
  String get agentApiKeysAdd => 'API 키 추가';

  @override
  String get agentApiKeysEdit => 'API 키 편집';

  @override
  String agentApiKeysUses(String name) {
    return '새 채팅에 $name 사용';
  }

  @override
  String get agentApiKeysLoadFailed => '저장된 키를 불러오지 못했어요';

  @override
  String get agentApiKeysUnsupported => '이 호스트는 아직 API 키를 지원하지 않아요. 호스트의 DSH Go를 업데이트한 뒤 다시 시도해 주세요.';

  @override
  String get agentsTitle => '에이전트';

  @override
  String agentsReady(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count개 사용 가능');
    return '$_temp0';
  }

  @override
  String get agentsInUse => '사용 중';

  @override
  String get agentsUse => '채팅하기';

  @override
  String get agentsNote => '코딩 에이전트는 이 호스트에서 실행되며 각자 자신의 계정 또는 API 키를 사용해요.';

  @override
  String get agentsManage => '에이전트 관리';

  @override
  String get agentsManageHint => '설치, 로그인, API 키 및 기본 설정';

  @override
  String agentsInstallHint(String name) {
    return '이 호스트에 $name 설치';
  }

  @override
  String get agentSignInClaude => 'Claude 계정으로 로그인';

  @override
  String get agentSignInCode => '인증 코드';

  @override
  String get agentSignInSwitchPaste => '브라우저에서 다른 계정으로 로그인';

  @override
  String get agentModeAcceptEdits => '편집 수락';

  @override
  String get agentModePlan => '계획 모드';

  @override
  String get agentModeBypass => '권한 건너뛰기';

  @override
  String get agentModeReadOnly => '읽기 전용';

  @override
  String get agentModeAuto => '자동';

  @override
  String get agentModeFullAccess => '전체 접근';

  @override
  String get agentControlModeAgyDefault => '파일 수정은 직접 진행하고 명령어 실행 전에 확인해요';

  @override
  String get agentControlModeAgyAuto => '대부분의 작업은 직접 진행하고 되돌릴 수 없는 작업만 확인해요';

  @override
  String get agentSettingsDefaultsUnknownModels => '모델 및 사고 깊이';

  @override
  String get agentsAfterInstall => '설치가 끝나면 여기서 로그인하고 API 키와 새 채팅의 모델 및 권한 기본값을 설정할 수 있어요.';

  @override
  String get agentsPick => '에이전트 선택';

  @override
  String get agentLiveTitle => '실행 중';

  @override
  String get agentLiveWaiting => '확인 대기 중';

  @override
  String get agentLiveIdle => '유휴';

  @override
  String get agentLiveEnd => '종료';

  @override
  String get agentLiveEndAll => '모두 종료';

  @override
  String get agentLiveEndSession => '세션 종료';

  @override
  String get agentLiveEndTitle => '이 세션을 종료할까요?';

  @override
  String agentLiveEndAllTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '이 세션 $count개를 종료할까요?',
      one: '이 세션을 종료할까요?',
    );
    return '$_temp0';
  }

  @override
  String get agentLiveEndBody => '아직 작업 중이에요. 종료하면 이번 턴은 끝나지 않지만 대화 기록은 유지되며 나중에 메시지를 보내 이어서 진행할 수 있어요.';

  @override
  String agentLiveEndFailed(String detail) {
    return '종료하지 못했어요: $detail';
  }

  @override
  String get agentLiveNote =>
      '에이전트는 채팅에 필요할 때만 시작되고 일정 시간 유휴 상태가 지속되면 자동으로 종료돼요. 종료돼도 기록은 유지되며 메시지를 보내면 이어서 진행할 수 있어요.';

  @override
  String get terminalOpenFailed => '지금은 터미널을 열 수 없어요';

  @override
  String get terminalRunThere => '터미널에서 실행';

  @override
  String get terminalCommandHint => '이 채팅의 폴더에서 터미널 열기';

  @override
  String agentLiveIdleFor(int minutes) {
    String _temp0 = intl.Intl.pluralLogic(minutes, locale: localeName, other: '$minutes분 유휴');
    return '$_temp0';
  }

  @override
  String get agentLimitsTitle => '실행 및 자동 종료';

  @override
  String get agentLimitsIdle => '유휴 자동 종료 시간';

  @override
  String get agentLimitsIdleNow => '즉시';

  @override
  String agentLimitsIdleMinutes(int minutes) {
    String _temp0 = intl.Intl.pluralLogic(minutes, locale: localeName, other: '$minutes분');
    return '$_temp0';
  }

  @override
  String get agentLimitsMax => '최대 동시 실행 수';

  @override
  String get agentLimitsNote => '유휴 상태이면서 어느 화면에도 열려 있지 않은 세션만 종료돼요. 작업 중이거나 확인을 기다리는 세션은 종료되지 않아요.';

  @override
  String agentLimitsFailed(String detail) {
    return '변경하지 못했어요: $detail';
  }

  @override
  String get agentSlashGroupApp => '앱';

  @override
  String get agentSlashModelHint => '모델과 사고 깊이 변경';

  @override
  String get agentSlashDetailsLabel => '상세 정보';

  @override
  String get agentSlashDetailsHint => '진행 상황, 서브 에이전트 및 변경 사항';

  @override
  String get agentSlashHistoryHint => '이전 세션 이어서 작업하기';

  @override
  String get agentCmdCost => '비용';

  @override
  String get agentCmdCostHint => '이번 세션의 사용 비용 확인';

  @override
  String get agentCmdUsage => '사용량';

  @override
  String get agentCmdUsageHint => '할당량 사용 현황 확인';

  @override
  String get agentCmdReview => '리뷰';

  @override
  String get agentCmdReviewHint => '변경 사항을 검토하고 문제 찾기';

  @override
  String get agentCmdSecurityReview => '보안 리뷰';

  @override
  String get agentCmdSecurityReviewHint => '변경 사항의 보안 문제 점검';

  @override
  String get agentCmdPrComments => 'PR 댓글';

  @override
  String get agentCmdPrCommentsHint => 'PR에 달린 댓글 읽기';

  @override
  String get agentCmdMcp => 'MCP';

  @override
  String get agentCmdMcpHint => '연결된 MCP 서버 확인';

  @override
  String get agentCmdAgents => '서브 에이전트';

  @override
  String get agentCmdAgentsHint => '실행 중인 서브 에이전트 확인';

  @override
  String get agentCmdMemory => '메모리';

  @override
  String get agentCmdMemoryHint => '에이전트의 장기 지침 편집';

  @override
  String get agentCmdTodos => '할 일';

  @override
  String get agentCmdTodosHint => '현재 할 일 목록 확인';

  @override
  String get agentCmdExport => '내보내기';

  @override
  String get agentCmdExportHint => '이번 대화를 텍스트로 내보내기';

  @override
  String get agentCmdHooks => '훅';

  @override
  String get agentCmdHooksHint => '도구 호출 전후로 자동 실행되는 명령어';

  @override
  String get agentCmdPlugin => '플러그인';

  @override
  String get agentCmdPluginHint => '플러그인 설치 및 관리';

  @override
  String get agentCmdAddDir => '폴더 추가';

  @override
  String get agentCmdAddDirHint => '접근할 수 있는 폴더 추가';

  @override
  String get agentCmdDiff => '변경 사항';

  @override
  String get agentCmdDiffHint => '워크스페이스의 미커밋 변경 사항 확인';

  @override
  String get agentCmdPlan => '계획';

  @override
  String get agentCmdPlanHint => '먼저 계획을 세운 뒤 실행';

  @override
  String get agentCmdMention => '파일 멘션';

  @override
  String get agentCmdMentionHint => '대화에 파일 추가';

  @override
  String get agentCmdUndo => '실행 취소';

  @override
  String get agentCmdUndoHint => '이전 턴의 변경 사항 되돌리기';

  @override
  String get agentCmdGoal => '목표';

  @override
  String get agentCmdGoalHint => '목표를 정하고 완료될 때까지 진행';

  @override
  String get agentCmdSchedule => '예약';

  @override
  String get agentCmdScheduleHint => '예약 작업 설정';

  @override
  String get agentCmdBrowser => '브라우저';

  @override
  String get agentCmdBrowserHint => '브라우저로 웹 페이지 열기 및 확인';

  @override
  String get agentWelcomeStarting => '시작하는 중…';

  @override
  String get agentIntroClaude => 'Claude 기반 코딩 에이전트';

  @override
  String get agentIntroCodex => 'OpenAI의 코딩 에이전트';

  @override
  String get agentIntroAgy => 'Google의 코딩 에이전트';

  @override
  String get agentIntroPi => '가벼운 오픈소스 코딩 에이전트';

  @override
  String get agentTipDetails => '상단 제목을 탭하면 진행 상황, 서브 에이전트, 변경 사항을 볼 수 있어요';

  @override
  String get agentTipHistory => '이전 세션은 사이드바에 있어요. 탭해서 이어서 작업하세요';

  @override
  String get agentSuggestExplain => '이 프로젝트 설명하기';

  @override
  String get agentSuggestExplainHint => '구조, 진입점 및 실행 방법';

  @override
  String get agentSuggestExplainPrompt =>
      '현재 폴더의 프로젝트를 읽고 어떤 프로젝트인지, 코드가 어떻게 구성되어 있는지, 진입점이 어디인지, 로컬에서 어떻게 실행하는지 설명해 주세요.';

  @override
  String get agentSuggestFix => '버그 찾아서 고치기';

  @override
  String get agentSuggestFixHint => '재현, 수정 및 검증';

  @override
  String get agentSuggestFixPrompt => '이 프로젝트에서 실제로 존재하는 버그를 하나 찾아 재현 방법을 설명한 뒤 수정하고, 관련 테스트나 검사를 실행해 해결되었는지 확인해 주세요.';

  @override
  String get agentSuggestTests => '테스트 추가하기';

  @override
  String get agentSuggestTestsHint => '테스트가 가장 부족한 부분 찾기';

  @override
  String get agentSuggestTestsPrompt => '이 프로젝트에서 가장 중요하면서도 테스트가 가장 부족한 로직을 찾아 테스트를 추가하고 통과시켜 주세요.';

  @override
  String get agentSuggestChanges => '최근 변경 사항 검토';

  @override
  String get agentSuggestChangesHint => '커밋 및 로컬 수정 사항';

  @override
  String get agentSuggestChangesPrompt =>
      '이 저장소의 최근 커밋과 아직 커밋되지 않은 변경 사항을 살펴보고 어떤 작업이 진행 중인지 요약한 뒤, 눈에 띄는 문제가 있다면 짚어 주세요.';

  @override
  String get androidShellTitle => 'Android Shell';

  @override
  String get androidShellEntryHint => '독립된 시스템 명령 채널, 기본 꺼짐';

  @override
  String get androidShellSubtitle => 'Shizuku 또는 직접 ADB로 이 기기의 Android 시스템 명령을 실행해요(Ubuntu의 bash와는 별개예요).';

  @override
  String get androidShellEnable => 'Android Shell 허용';

  @override
  String get androidShellEnableHint =>
      '방해 금지 모드나 화면 확인 생략 설정과 연동되지 않는 독립 스위치예요.\n\nAndroid 명령 채널만 추가되며 Ubuntu의 bash / run_code에는 영향을 주지 않고 함께 사용할 수 있어요.';

  @override
  String get androidShellConfirmationNote => '모든 명령은 확인이 필요하며 시스템 설정과 파일을 변경할 수 있어요.';

  @override
  String get androidShellMasterOff => '먼저 이전 페이지에서 \'휴대폰 제어\'를 켜주세요.';

  @override
  String get androidShellRiskTitle => 'Android 시스템 명령 실행을 허용할까요?';

  @override
  String get androidShellRiskBody =>
      '선택한 채널의 실제 UID로 실행되며 앱, 시스템 설정, 공유 파일을 수정할 수 있어 화면 앱 제한 목록으로 완전히 차단되지 않아요.\n\n모든 명령은 여전히 네이티브 확인이 필요해요. 신뢰할 수 있는 명령만 허용하세요.';

  @override
  String get androidShellRiskAction => 'Android Shell 허용';

  @override
  String get androidShellBackend => '연결 방식';

  @override
  String get androidShellDetails => '상세 정보';

  @override
  String get androidShellReady => '연결됨';

  @override
  String get androidShellShizukuHint => '실행 중인 Shizuku를 사용해요(별도 권한 필요). Android 14, 접근성 또는 방해 금지 모드가 필요하지 않아요.';

  @override
  String get androidShellAdb => '직접 ADB';

  @override
  String get androidShellAdbHint => '앱 전용 비공개 ADB 신원으로 이 기기의 무선 디버깅에만 연결해요. 다른 기기에는 연결하지 않아요.';

  @override
  String get androidShellInstalled => 'Shizuku 설치됨';

  @override
  String get androidShellRunning => 'Shizuku 실행 중';

  @override
  String get androidShellGranted => 'Shizuku 승인됨';

  @override
  String get androidShellPaired => 'ADB 페어링됨';

  @override
  String get androidShellConnected => 'ADB 연결됨';

  @override
  String get androidShellAuthorize => 'Shizuku 권한 요청';

  @override
  String get androidShellAuthorizeHint =>
      '먼저 Shizuku를 설치하고 실행한 뒤 여기를 눌러 dsh-Go를 승인하세요. 이 페이지를 열거나 새로고침해도 자동으로 팝업이 뜨지 않아요.';

  @override
  String get androidShellStatus => '실행 상태';

  @override
  String get androidShellUid => '실제 UID';

  @override
  String get androidShellUidUnknown => '아직 보고되지 않음';

  @override
  String get androidShellRefresh => '상태 새로고침';

  @override
  String get androidShellStop => 'Android Shell 중지';

  @override
  String get androidShellStopHint => '실행 중인 명령을 취소하고 독립 Shell을 중지해요. 화면 제어는 유지돼요.';

  @override
  String get androidShellPairingGuide =>
      '\'개발자 옵션 → 무선 디버깅\'에서 \'페어링 코드로 기기 페어링\'을 누르세요. 페어링 코드는 일회용이며 저장되거나 로그에 기록되지 않아요.';

  @override
  String get androidShellStartPairing => '페어링 안내 열기';

  @override
  String get androidShellPair => '페어링 코드 입력';

  @override
  String get androidShellPairSubmit => '페어링';

  @override
  String get androidShellPairCode => '6자리 페어링 코드';

  @override
  String get androidShellPairPort => '페어링 포트 (선택)';

  @override
  String get androidShellPairPortHint => '페어링 팝업에 표시된 포트를 입력하세요(무선 디버깅 메인 화면의 연결 포트가 아니에요). 비워두면 자동으로 찾아요.';

  @override
  String get androidShellConnect => 'ADB 연결';

  @override
  String get androidShellConnectChannel => '선택한 채널 연결';

  @override
  String get androidShellConnectPort => '연결 포트 (선택)';

  @override
  String get androidShellConnectPortHint =>
      '무선 디버깅 메인 화면의 \'IP 주소 및 포트\'에 표시된 포트를 입력하세요(페어링 포트가 아니에요). 이 기기에만 연결되며 비워두면 자동으로 찾아요.';

  @override
  String androidShellErrorCode(String code) {
    return '오류 코드: $code';
  }

  @override
  String androidShellLimits(int seconds, int bytes) {
    return '명령당 최대 $seconds초, 출력 최대 $bytes바이트';
  }

  @override
  String get androidShellErrorDisabled => 'Android Shell이 꺼져 있어요.';

  @override
  String get androidShellErrorNotConnected => '선택한 채널이 아직 연결되지 않았어요.';

  @override
  String get androidShellErrorShizukuMissing => '먼저 Shizuku를 설치해 주세요.';

  @override
  String get androidShellErrorShizukuStopped => '먼저 Shizuku를 실행한 뒤 상태를 새로고침하세요.';

  @override
  String get androidShellErrorPermissionRequired => 'Shizuku에서 직접 권한을 승인해 주세요.';

  @override
  String get androidShellErrorAdbNotPaired => '먼저 이 기기의 무선 디버깅 페어링을 완료한 뒤 ADB를 연결하세요.';

  @override
  String get androidShellErrorConnectFailed => '연결에 실패했어요. 선택한 채널과 무선 디버깅 연결 포트를 확인한 뒤 다시 시도하세요.';

  @override
  String get androidShellErrorIdentityChanged => '채널 신원이 변경되었어요. 중지한 뒤 다시 승인하거나 연결하세요.';

  @override
  String get androidShellErrorHelperStartFailed => 'Android Shell 보조 프로세스를 시작하지 못해 명령이 실행되지 않았어요.';

  @override
  String get androidShellErrorBusy => '다른 작업이 진행 중이에요. 잠시 후 다시 시도하거나 Android Shell을 먼저 중지하세요.';

  @override
  String get androidShellErrorInvalidArguments => '형식이 올바르지 않아요. 페어링 코드는 6자리 숫자, 포트는 1–65535 범위여야 해요.';

  @override
  String get androidShellErrorCancelled => '작업이 취소되었어요.';

  @override
  String get androidShellErrorTimeout => '작업 시간이 초과되었어요. 먼저 결과를 확인하세요. 이미 전송된 명령은 자동으로 재시도하지 마세요.';

  @override
  String get androidShellErrorConfirmationDenied => '명령 실행이 승인되지 않았어요.';

  @override
  String get androidShellErrorCleanupFailed => '중지 정리 작업이 완료되지 않았어요. 다시 중지를 시도하고 새 명령 실행은 잠시 보류하세요.';

  @override
  String get androidShellErrorLocked => '휴대폰이 잠겨 있어요. 잠금을 해제한 뒤 다시 시도하세요.';

  @override
  String get androidShellErrorConfirmationUnavailable => '현재 네이티브 확인 창을 표시할 수 없어요. 앱으로 돌아가 알림 권한을 확인하세요.';

  @override
  String get androidShellErrorTransportLost => '채널 연결이 끊어졌어요. 먼저 결과를 확인하고 이미 전송된 명령은 자동으로 재시도하지 마세요. 필요하면 다시 연결하세요.';

  @override
  String get androidShellErrorProtocolMismatch => '현재 버전에서는 이 Shell 프로토콜을 지원하지 않아요. 앱을 업데이트해 주세요.';

  @override
  String get androidShellErrorNativeUnavailable => '이 빌드에서는 Android Shell 네이티브 모듈을 사용할 수 없어요.';

  @override
  String get androidShellErrorInvalidResponse => '유효한 네이티브 상태를 받지 못했어요. 새로고침하거나 앱을 업데이트해 주세요.';

  @override
  String get androidShellErrorStopped => '이번 실행이 종료되었거나 일시 중지되었어요. 다시 켠 뒤 시도하세요.';

  @override
  String get androidShellErrorStopFailed => '중지 여부를 확인하지 못했어요. 상태를 새로고침하고 다시 중지를 시도하세요.';

  @override
  String get androidShellErrorUnknown => '작업 결과를 확인하지 못했어요. 먼저 결과를 확인하세요. 이미 전송된 명령은 자동으로 재시도하지 마세요.';

  @override
  String get androidBackgroundProtectionTitle => '강화 백그라운드 보호';

  @override
  String get androidBackgroundProtectionAudioHint => '로컬 작업이 백그라운드로 전환될 때 무음 오디오를 재생해 유지해요. 배터리가 약간 더 소모될 수 있어요.';

  @override
  String get androidBackgroundProtectionLocationHint =>
      '대략적인 위치 정보로 백그라운드 실행을 유지해요. 배터리가 약간 더 소모될 수 있으며 좌표는 저장하거나 전송하지 않아요. 끄면 위치 업데이트만 중단되며 시스템 권한은 철회되지 않아요.';

  @override
  String get androidBackgroundProtectionNeedsLocation => '위치 권한이 아직 없어요. 여기를 눌러 앱 설정 › \'권한\'에서 허용해 주세요.';

  @override
  String get androidBackgroundProtectionNeedsAlways =>
      '백그라운드 위치가 아직 활성화되지 않았어요. 여기를 눌러 앱 설정 › \'권한\'에서 위치를 \'항상 허용\'으로 변경해 주세요.';

  @override
  String get backgroundProtectionDescription => '기본적으로 꺼져 있어요. 로컬 작업이 백그라운드로 전환될 때만 동작하며, 시스템이 여전히 일시 중지할 수 있어요.';

  @override
  String get backgroundProtectionAudio => '무음 오디오 보호';

  @override
  String get backgroundProtectionAudioHint => '작업 중 백그라운드에서 무음을 재생해 유지해요. 배터리 소모가 늘어나며 녹음, 통화, 음성 읽기에는 영향을 주지 않아요.';

  @override
  String get backgroundProtectionLocation => '백그라운드 위치 보호';

  @override
  String get backgroundProtectionLocationHint => '\'항상 허용\' 위치 권한이 필요해요. 배터리 소모가 늘어나고 위치 개인정보에 접근하지만 좌표는 절대 저장하지 않아요.';

  @override
  String get backgroundProtectionTask => '연속 작업 보호';

  @override
  String get backgroundProtectionTaskHint => '로컬 작업 중에만 시스템 장기 실행 작업을 요청해요. 동작 여부는 빌드 버전과 시스템 허용 여부에 따라 달라져요.';

  @override
  String get backgroundProtectionStatus => '현재 상태';

  @override
  String get backgroundProtectionOff => '강화 보호 꺼짐';

  @override
  String get backgroundProtectionReady => '켜짐, 대기 중(로컬 작업이 백그라운드로 전환되면 자동으로 시작돼요).';

  @override
  String get backgroundProtectionAudioActive => '무음 오디오 보호 실행 중';

  @override
  String get backgroundProtectionLocationActive => '백그라운드 위치 보호 실행 중';

  @override
  String get backgroundProtectionBothActive => '무음 오디오 및 백그라운드 위치 보호 실행 중';

  @override
  String get backgroundProtectionTaskActive => '시스템 연속 작업 보호 실행 중';

  @override
  String get backgroundProtectionLocationRestricted => '시스템에서 위치 권한을 제한해 켤 수 없어요. 긴 작업은 앱을 열어두거나 원격 호스트를 사용하는 것이 좋아요.';

  @override
  String get backgroundProtectionNeedsAlways => '위치 보호가 아직 활성화되지 않았어요. 여기를 눌러 시스템 설정에서 위치를 \'항상 허용\'으로 변경해 주세요.';

  @override
  String get backgroundProtectionLocationServicesOff => '시스템 위치 서비스가 꺼져 있어요. 여기를 눌러 확인하세요.';

  @override
  String get backgroundProtectionTaskUnavailable => '현재 빌드에서는 시스템 연속 작업을 지원하지 않아요. 긴 작업은 앱을 열어두거나 원격 호스트를 사용하는 것이 좋아요.';

  @override
  String get backgroundProtectionUnavailable => '백그라운드 보호를 지금 사용할 수 없어요. 앱으로 돌아와 다시 시도하거나 긴 작업은 원격 호스트를 사용해 주세요.';

  @override
  String get backgroundProtectionCleanup => '이전 백그라운드 보호를 정리하고 있어요. 잠시만 기다려 주세요.';

  @override
  String get backgroundProtectionUpdateFailed => '백그라운드 보호를 업데이트하지 못했어요. 상태를 확인한 뒤 다시 시도해 주세요.';

  @override
  String get remoteBackgroundProtectionTitle => '원격 연결 유지 보호';

  @override
  String get remoteBackgroundAudioHint =>
      '백그라운드로 전환될 때 무음을 재생해 연결을 유지해요. 배터리가 약간 더 소모될 수 있으며 시스템이 여전히 연결을 일시 중지할 수 있어요.';

  @override
  String get remoteBackgroundLocationHint =>
      '대략적인 위치 정보만 사용해 백그라운드에서 유지해요. 백그라운드 권한이 필요하고 배터리가 약간 더 소모될 수 있으며 좌표는 저장하거나 전송하지 않아요.';

  @override
  String get remoteBackgroundLocationPermission => '먼저 백그라운드 위치 권한을 허용한 뒤 켜주세요.';

  @override
  String get botsFolderGone => '이 폴더는 더 이상 존재하지 않아요';

  @override
  String get botsFolderReadFailed => '이 폴더를 읽지 못했어요';

  @override
  String get botsFolderOpenFailed => '이 폴더를 열 수 없어요';

  @override
  String botsFolderCount(int count) {
    return '폴더 $count개';
  }

  @override
  String get botsWorkingFolder => '작업 디렉터리';

  @override
  String get botsFolderTeamDefault => '팀 워크스페이스';

  @override
  String get botsFolderRoomDefault => '각 봇의 개별 디렉터리';

  @override
  String get botsFolderHint => '연결된 호스트의 폴더예요.';

  @override
  String get botsFolderCurrent => '현재 디렉터리';

  @override
  String get botsFolderUnavailable => '연결이나 폴더가 변경되었어요. 다시 열어 계속해 주세요.';

  @override
  String get botsFolderNoChoices => '호스트에 다른 폴더가 없어요.';

  @override
  String get botsFolderConfirm => '이 작업 디렉터리를 사용할까요?';

  @override
  String get botsFolderRefused => '호스트가 이 폴더를 거부했어요. 삭제되었거나 접근 권한이 없거나 보호된 경로일 수 있어요. 다른 폴더를 선택하거나 다시 시도해 주세요.';

  @override
  String botsChildCount(int count) {
    return '하위 에이전트 $count개';
  }

  @override
  String get botsCurrentChat => '현재 채팅';

  @override
  String botsSubagentCount(int count) {
    return '서브 에이전트 $count개';
  }

  @override
  String botsRunningCount(int count) {
    return '$count개 실행 중';
  }

  @override
  String botsFailedCount(int count) {
    return '$count개 오류';
  }

  @override
  String botsNestedCount(int count) {
    return '하위 에이전트 $count개 포함';
  }

  @override
  String botsBackToParent(String title) {
    return '\'$title\'(으)로 돌아가기';
  }

  @override
  String botsTeamMemberCount(int count) {
    return '에이전트 팀, 멤버 $count명';
  }

  @override
  String get botsAgentTeam => '에이전트 팀';

  @override
  String botsSubagentRunningCount(int count, int running) {
    return '서브 에이전트 $count개, $running개 실행 중';
  }

  @override
  String get botsSubagents => '서브 에이전트';

  @override
  String get botsNoSubagents => '파견된 서브 에이전트가 없어요';

  @override
  String get botsOpenChatFirst => '먼저 채팅을 열어 주세요';

  @override
  String get botsTeamReadFailed => '팀 정보를 불러오지 못했어요';

  @override
  String get botsNoTeamOnHost => '이 호스트에는 에이전트 팀이 없어요';

  @override
  String get botsTeamNotEnabled => '에이전트 팀이 꺼져 있어요';

  @override
  String get botsTeamDescription => '여러 에이전트가 하나의 작업 보드를 공유하며 협업해요';

  @override
  String get botsTeamEnabling => '켜는 중…';

  @override
  String get botsTeamEnable => '팀 켜기';

  @override
  String botsMembersWorking(int count) {
    return '멤버 $count명이 작업 중이에요';
  }

  @override
  String get botsTeamStandby => '모두 대기 중';

  @override
  String get botsMembers => '멤버';

  @override
  String get botsTasks => '작업';

  @override
  String get botsTeamRecordUnreadable => '팀 기록 중 한 항목을 읽지 못했어요';

  @override
  String get botsMessages => '메시지';

  @override
  String get botsOwner => '담당자';

  @override
  String get botsTeamCreateHint => '채팅에서 AI에게 팀을 구성해 달라고 요청해 보세요';

  @override
  String get botsCurrent => '현재';

  @override
  String get botsNoTasks => '아직 작업이 없어요';

  @override
  String get botsTodo => '할 일';

  @override
  String get botsUnassigned => '미배정';

  @override
  String botsTaskWaitingFor(String dependencies) {
    return '$dependencies 대기 중';
  }

  @override
  String get botsWriteOverlap => '쓰기 범위가 겹쳐요';

  @override
  String get botsWaitingDependencies => '선행 작업 대기';

  @override
  String get botsReadyToStart => '시작 가능';

  @override
  String get botsTaskId => 'ID';

  @override
  String get botsDependencies => '선행 작업';

  @override
  String get botsWriteScopes => '쓰기 범위';

  @override
  String get botsMessagesReadFailed => '메시지를 불러오지 못했어요';

  @override
  String get botsNoMemberMessages => '아직 멤버 간 메시지가 없어요';

  @override
  String get botsMessagesIncomplete => '일부 멤버의 메시지를 불러오지 못했어요 · 다시 시도';

  @override
  String botsDateTime(String date, String time) {
    return '$date $time';
  }

  @override
  String get botsViewDetails => '세부 정보 보기';

  @override
  String get botsAdmin => '관리자';

  @override
  String get botsFullTextChanged => '대화가 변경되었어요';

  @override
  String get botsFullTextReopen => '이 메시지를 다시 열어 주세요';

  @override
  String get botsFullTextReadFailed => '전문을 불러오지 못했어요';

  @override
  String get botsShowAll => '모두 보기';

  @override
  String get botsImagePlaceholder => '[이미지]';

  @override
  String get botsSending => '전송 중';

  @override
  String get botsWriteOwn => '직접 입력';

  @override
  String get botsSubmit => '제출';

  @override
  String botsChooseModelFor(String name) {
    return '$name의 모델을 선택해 주세요';
  }

  @override
  String get botsModelGreeting => '모델을 고르면 먼저 인사를 건네어요';

  @override
  String get botsChooseModel => '모델 선택';

  @override
  String get botsSkipAnswer => '건너뛰기';

  @override
  String get botsBotGone => '이 봇은 더 이상 존재하지 않아요';

  @override
  String get botsWaitingModel => '모델 선택 대기 중';

  @override
  String get botsThinking => '생각하는 중';

  @override
  String get botsMainBot => '메인 봇';

  @override
  String get botsIdle => '유휴';

  @override
  String get botsAnsweredQuestion => '질문에 답변했어요';

  @override
  String get botsEarlierMessages => '이전 메시지';

  @override
  String botsComposerHint(String name) {
    return '$name에게 메시지 보내기…';
  }

  @override
  String botsDeleteNamed(String name) {
    return '\'$name\'을(를) 삭제할까요?';
  }

  @override
  String get botsDeleteBotBody => '대화는 그대로 남고 기억은 보관함으로 이동해요.';

  @override
  String get botsTokensToday => '24시간 토큰';

  @override
  String get botsMemoryUnit => '개 기억';

  @override
  String get botsRoomUnit => '개 그룹 채팅';

  @override
  String get botsProfile => '프로필';

  @override
  String get botsModel => '모델';

  @override
  String get botsBotName => '이름';

  @override
  String get botsRole => '역할';

  @override
  String get botsWriterExample => '예: 작가';

  @override
  String get botsInstructions => '지침';

  @override
  String get botsInstructionsHint => '어떤 방식으로 작업해야 하는지 적어 주세요';

  @override
  String get botsColor => '색상';

  @override
  String get botsUsage => '사용량';

  @override
  String get botsUsageScanning => '이전 채팅을 집계하고 있어요. 곧 합계가 채워져요.';

  @override
  String get botsUsageRefresh => '새로고침';

  @override
  String get botsToday => '최근 24시간';

  @override
  String get botsLastWeek => '최근 7일';

  @override
  String get botsLastMonth => '최근 30일';

  @override
  String botsMonthCalls(int count) {
    return '최근 30일 · $count회 호출';
  }

  @override
  String get botsFullRecord => '전체 기록';

  @override
  String get botsEveryToolCall => '모든 도구 호출';

  @override
  String get botsUnsetMain => '메인 봇 해제';

  @override
  String get botsSetMain => '메인 봇으로 설정';

  @override
  String get botsDeleteBot => '봇 삭제';

  @override
  String get botsEffortOff => '추론 끄기';

  @override
  String get botsEffortMinimal => '최소';

  @override
  String get botsEffortLow => '낮음';

  @override
  String get botsEffortMedium => '보통';

  @override
  String get botsEffortHigh => '높음';

  @override
  String get botsEffortMax => '최대';

  @override
  String botsNamedRecord(String name) {
    return '$name · 전체 기록';
  }

  @override
  String get botsOrganizingNotes => '노트 정리 중';

  @override
  String get botsToolRun => '명령 실행';

  @override
  String get botsToolRead => '파일 보기';

  @override
  String get botsToolEdit => '파일 수정';

  @override
  String get botsToolSearch => '웹 검색';

  @override
  String get botsToolBrowse => '웹페이지 보기';

  @override
  String get botsToolMessage => '다른 봇에게 연락';

  @override
  String get botsToolGroup => '그룹에서 대화';

  @override
  String get botsToolMemory => '기억 정리';

  @override
  String get botsToolRecall => '기록 살펴보기';

  @override
  String get botsToolTeam => '팀 조율';

  @override
  String get botsToolAsk => '질문 준비';

  @override
  String get botsToolWork => '작업';

  @override
  String get botsJustNow => '방금 전';

  @override
  String botsCountHundredMillion(String value) {
    return '$value억';
  }

  @override
  String botsCountTenThousand(String value) {
    return '$value만';
  }

  @override
  String get botsModelNotSelected => '선택되지 않음';

  @override
  String botsYourPreview(String preview) {
    return '나: $preview';
  }

  @override
  String botsEventWorking(String name) {
    return '$name이(가) 작업을 시작했어요';
  }

  @override
  String botsEventApproval(String name) {
    return '$name이(가) 승인을 기다리고 있어요';
  }

  @override
  String botsEventDone(String name) {
    return '$name의 작업이 끝났어요';
  }

  @override
  String botsEventStopped(String name) {
    return '$name의 작업을 중지했어요';
  }

  @override
  String botsEventFailed(String name) {
    return '$name이(가) 답변하지 못했어요';
  }

  @override
  String botsEventMissed(String name) {
    return '$name이(가) 제때 응답하지 않았어요';
  }

  @override
  String botsEventLookup(String name) {
    return '$name이(가) 자신의 채팅 기록을 살펴봤어요';
  }

  @override
  String botsEventLookupQuery(String name, String query) {
    return '$name이(가) 자신의 채팅에서 \'$query\'을(를) 찾았어요';
  }

  @override
  String botsEventResumed(String name) {
    return '$name이(가) 재시작 후 작업을 이어갔어요';
  }

  @override
  String botsEventCut(String name) {
    return '$name이(가) 다시 재시작으로 중단되어 멈췄어요';
  }

  @override
  String get botsAutomation => '자동화 작업';

  @override
  String botsAutomationText(String text) {
    return '자동화 작업: $text';
  }

  @override
  String get botsOtherBot => '다른 봇';

  @override
  String botsMessageFrom(String name) {
    return '$name의 메시지';
  }

  @override
  String botsEventReplied(String name) {
    return '$name이(가) 답장했어요';
  }

  @override
  String get botsGroupReplied => '그룹에 새 답장이 있어요';

  @override
  String botsNamedGroupReplied(String name) {
    return '\'$name\' 그룹에 새 답장이 있어요';
  }

  @override
  String botsEventCalledStop(String name) {
    return '$name이(가) 작업을 중지했어요';
  }

  @override
  String get botsChooseMember => '멤버 선택';

  @override
  String get botsMentionMember => '멤버 멘션';

  @override
  String get botsRelayUnavailable => '릴레이 연결에서는 봇을 사용할 수 없어요';

  @override
  String get botsUseSsh => '이 컴퓨터에 SSH로 연결하면 봇을 사용할 수 있어요';

  @override
  String get botsTeamLoadFailed => '봇 팀을 불러오지 못했어요';

  @override
  String botsBotCount(int count) {
    return '봇 $count개';
  }

  @override
  String botsRoomCount(int count) {
    return '그룹 채팅 $count개';
  }

  @override
  String get botsNewBot => '새 봇';

  @override
  String get botsGroupChat => '그룹 채팅';

  @override
  String get botsNewGroup => '새 그룹 채팅';

  @override
  String get botsDuplicateCreated => '복제했어요. 잠시 후 목록에 표시돼요.';

  @override
  String get botsDuplicate => '봇 복제';

  @override
  String get botsDuplicateHint => '설정은 유지하고 채팅과 기억은 새로 시작해요';

  @override
  String botsDuplicateNamed(String name) {
    return '$name을(를) 복제할까요?';
  }

  @override
  String get botsDuplicateBody =>
      '새 봇은 역할, 지침, 모델 설정을 그대로 이어받되 채팅과 개인 기억은 새로 시작하며 이름은 호스트가 배정해요. 모델이 준비되어 있으면 먼저 인사를 건네어요.';

  @override
  String get botsChooseModelStart => '시작할 모델 선택';

  @override
  String get botsNoChats => '아직 채팅이 없어요';

  @override
  String botsUnreadCount(int count) {
    return '읽지 않음 $count개';
  }

  @override
  String get botsMainTag => '메인';

  @override
  String get botsMemberNeedsApproval => '승인을 기다리는 멤버가 있어요';

  @override
  String botsNamedWorking(String name) {
    return '$name 작업 중';
  }

  @override
  String botsNamesWorking(String names) {
    return '$names 작업 중';
  }

  @override
  String botsMemberCount(int count) {
    return '멤버 $count명';
  }

  @override
  String get botsUpdateRequired => 'DS Bot 업데이트가 필요해요';

  @override
  String get botsInstall => 'DS Bot 설치';

  @override
  String get botsUpdateForPhone => '휴대폰에서 사용하려면 최신 버전으로 업데이트해 주세요';

  @override
  String get botsInstallDescription => '각자의 기억과 역할을 가진 상시 대기 봇 팀';

  @override
  String botsInstallOnHost(String host) {
    return '$host에 설치하면 바로 사용할 수 있어요';
  }

  @override
  String botsRunsOnHost(String host) {
    return '$host에서 실행됨';
  }

  @override
  String get botsInstalling => '설치 중';

  @override
  String get botsMemory => '기억';

  @override
  String get botsEditMemory => '기억 편집';

  @override
  String get botsAddMemory => '기억 추가';

  @override
  String get botsMemoryReplyExample => '예: 답변은 간결하게 해 줘';

  @override
  String get botsMemoryDraftExample => '예: 금요일 전까지 초안 제출';

  @override
  String botsMemoryCount(int count) {
    return '기억 · $count';
  }

  @override
  String get botsMemoryReadFailed => '기억을 불러오지 못했어요';

  @override
  String get botsSummary => '요약';

  @override
  String get botsNoMemory => '아직 기억이 없어요';

  @override
  String get botsTeam => '팀';

  @override
  String get botsSelf => '개인';

  @override
  String get botsWrittenByYou => '직접 작성함';

  @override
  String get botsNameRequired => '이름을 입력해 주세요';

  @override
  String get botsRoleHint => '어떤 일을 하는지 한 문장으로 적어 주세요';

  @override
  String get botsNewInstructionsHint => '작업 방식과 유의 사항을 적어 주세요';

  @override
  String get botsAppearance => '스타일';

  @override
  String get botsCreating => '만드는 중';

  @override
  String get botsGroupNameOptional => '그룹 이름 (선택)';

  @override
  String botsMembersSelected(int count) {
    return '멤버 · $count명 선택됨';
  }

  @override
  String get botsPickTwoBots => '봇을 최소 2개 선택해 주세요';

  @override
  String get botsFullText => '전문';

  @override
  String botsTextPartial(String count) {
    return '앞 $count자만 표시했어요';
  }

  @override
  String get botsTextCompletenessUnknown => '전체 내용인지 확인할 수 없어요';

  @override
  String get botsRoomGone => '이 그룹 채팅은 더 이상 존재하지 않아요';

  @override
  String botsNamedSpeaking(String name) {
    return '$name 발언 중';
  }

  @override
  String botsNamedActivity(String name, String activity) {
    return '$name: $activity';
  }

  @override
  String get botsWorking => '작업 중';

  @override
  String get botsDiscussing => '토론 중';

  @override
  String get botsTyping => '입력 중';

  @override
  String get botsGroupComposerHint => '모두에게 메시지 보내기…';

  @override
  String get botsDecline => '거부';

  @override
  String get botsAllowOnce => '이번만 허용';

  @override
  String get botsPrivateChat => '1:1 채팅';

  @override
  String get botsSetAdmin => '관리자로 지정';

  @override
  String get botsRemoveMember => '그룹에서 내보내기';

  @override
  String get botsDeleteRoomBody => '그룹 대화 기록은 유지되고 그룹 기억은 보관함으로 이동해요.';

  @override
  String botsNamedAdmin(String name) {
    return '관리자 $name';
  }

  @override
  String botsRoomWorkingCount(int count) {
    return '$count명 작업 중';
  }

  @override
  String botsMembersCountTitle(int count) {
    return '멤버 · $count';
  }

  @override
  String get botsStopMember => '중지';

  @override
  String get botsAddMember => '멤버 추가';

  @override
  String get botsWhoAnswers => '응답 순서';

  @override
  String get botsAdminFirst => '관리자 먼저 답변';

  @override
  String get botsEveryoneInTurn => '모두 차례대로';

  @override
  String get botsGroupName => '그룹 이름';

  @override
  String get botsGroupNotice => '그룹 공지';

  @override
  String get botsGroupNoticeHint => '모든 멤버가 발언하기 전에 확인해요';

  @override
  String get botsDeleteGroup => '그룹 삭제';

  @override
  String get botsDiscardTitle => '변경 내용을 버릴까요?';

  @override
  String get botsKeepEditing => '계속 편집';

  @override
  String get botsDiscard => '버리기';

  @override
  String get botsProgress => '진행 상황';

  @override
  String get botsGlyphRun => '실행';

  @override
  String get botsGlyphJobOutput => '백그라운드 작업 보기';

  @override
  String get botsGlyphJobs => '백그라운드 작업';

  @override
  String get botsGlyphStopJob => '백그라운드 작업 중지';

  @override
  String get botsGlyphRead => '읽기';

  @override
  String get botsGlyphImage => '이미지 보기';

  @override
  String get botsGlyphDeliver => '파일 전달';

  @override
  String get botsGlyphWrite => '쓰기';

  @override
  String get botsGlyphSearch => '검색';

  @override
  String get botsGlyphFindFiles => '파일 찾기';

  @override
  String get botsGlyphOpenWeb => '웹페이지 열기';

  @override
  String get botsGlyphMessageAgent => '서브 에이전트에게 메시지';

  @override
  String get botsGlyphInterruptAgent => '서브 에이전트 중단';

  @override
  String get botsGlyphListModels => '서브 에이전트 모델 목록';

  @override
  String get botsGlyphWorkflow => '워크플로';

  @override
  String get botsGlyphLoop => '반복 작업';

  @override
  String get botsGlyphSkill => '스킬 사용';

  @override
  String get botsGlyphTodo => '할 일 업데이트';

  @override
  String get botsGlyphSetGoal => '목표 설정';

  @override
  String get botsGlyphViewGoal => '목표 보기';

  @override
  String get botsGlyphUpdateGoal => '목표 업데이트';

  @override
  String get botsGlyphAsk => '질문';

  @override
  String get botsCommunityEmpty => '아직 콘텐츠가 없어요';

  @override
  String get botsCommunityGroups => '커뮤니티 그룹';

  @override
  String get botsCommunity => '커뮤니티';

  @override
  String get botsForum => '포럼';

  @override
  String get botsForumSubtitle => '질문하고, 공유하고, 함께 이야기해요';

  @override
  String get botsProjectHome => 'DSH Go 프로젝트 홈';

  @override
  String get botsOpenSource => '오픈소스 프로젝트';

  @override
  String get botsPluginCatalogFailed => '플러그인 카탈로그를 열지 못했어요';

  @override
  String get botsTapRetry => '눌러서 다시 시도';

  @override
  String get botsFeaturedPlugins => '추천 플러그인';

  @override
  String botsPluginSource(String source) {
    return '플러그인 정보 출처: $source';
  }

  @override
  String get botsPromptIdeas => '활용 팁';

  @override
  String get botsUpdates => '업데이트 소식';

  @override
  String get botsLink => '링크';

  @override
  String botsLinkOpenFailed(String host) {
    return '$host 주소를 열지 못했어요';
  }

  @override
  String botsYearMonth(int year, String month) {
    return '$year년 $month월';
  }

  @override
  String get botsCopyGroupNumber => '그룹 번호 복사';

  @override
  String botsQrCodeLabel(String title) {
    return '$title QR 코드';
  }

  @override
  String get botsFiles => '파일';

  @override
  String get botsEmptyCell => '(비어 있음)';

  @override
  String botsYesterdayTime(String time) {
    return '어제 $time';
  }

  @override
  String get botsOutsideWorkspace => '워크스페이스 밖';

  @override
  String get botsNotFolder => '폴더가 아니에요';

  @override
  String get botsChatNotFound => '이 채팅을 찾을 수 없어요';

  @override
  String get botsBrowseUnsupported => '이 연결에서는 파일 탐색을 지원하지 않아요';

  @override
  String get botsWorkspace => '워크스페이스';

  @override
  String get botsSearchFiles => '파일 검색';

  @override
  String get botsGoUp => '상위 폴더로';

  @override
  String get botsEmptyFolder => '빈 폴더';

  @override
  String botsFileCount(int count) {
    return '파일 $count개';
  }

  @override
  String botsTruncatedItems(int count) {
    return '처음 $count개 항목만 표시했어요';
  }

  @override
  String get botsMoreActions => '더 많은 작업';

  @override
  String get botsSearchFailed => '검색하지 못했어요';

  @override
  String get botsNoResults => '결과가 없어요';

  @override
  String get botsCopyPath => '경로 복사';

  @override
  String get botsPetOutsideApp => '앱 밖에서 표시';

  @override
  String get botsPetNotAuthorized => '권한 없음';

  @override
  String get botsPetDisplayWhen => '표시 시점';

  @override
  String get botsPetWhenActive => '활동 중일 때만';

  @override
  String get botsPetAlways => '항상 표시';

  @override
  String get botsPetFadeIdle => '대기 중 흐리게';

  @override
  String get botsPetFadeIdleHint => '일이 없을 때는 펫과 컴패니언이 살짝 흐려져 화면을 덜 가려요';

  @override
  String get botsPetOverlayShows => '플로팅 창에 표시할 대상';

  @override
  String get botsPetOverlayPixel => '픽셀 펫';

  @override
  String get botsPetOverlayCompanion => '하우스의 컴패니언';

  @override
  String botsPetOverlayCompanionNamed(String name) {
    return '하우스의 $name';
  }

  @override
  String get botsPetOverlayNoPack => '먼저 컴패니언 하우스에서 캐릭터를 초대해 주세요';

  @override
  String get botsPetOverlayPackBroken => '캐릭터 팩이 완전하지 않아요. 컴패니언 하우스에서 다시 불러와 주세요';

  @override
  String get botsPetOverlayUnavailable => '지금 이 기기에서는 컴패니언을 띄울 수 없어요';

  @override
  String get botsPetOverlayCompanionHint => '한 번 탭해 교감하고, 두 번 탭해 채팅을 열어요. 픽셀 펫보다 배터리를 더 사용하며 화면이 꺼지거나 숨겨지면 멈춰요';

  @override
  String get botsPetOverlayLoading => '컴패니언을 불러오는 중…';

  @override
  String get botsPetOverlayFallback => '컴패니언을 불러오지 못해 잠시 픽셀 펫이 대신할게요';

  @override
  String get botsPetOverlayFraming => '프레이밍';

  @override
  String get botsPetOverlayFramingFull => '전신';

  @override
  String get botsPetOverlayFramingHalf => '상반신';

  @override
  String get botsPetOverlayFramingHint => '프레이밍을 바꾸면 캐릭터를 다시 불러와요';

  @override
  String get botsPetSwitchDisabled => '스위치가 눌리지 않아요';

  @override
  String get botsPetRestrictedSettings => '제한된 설정 허용';

  @override
  String get botsPetHiddenToday => '오늘은 숨겨져 있어요';

  @override
  String get botsPetRestore => '복원';

  @override
  String get botsPetChange => '펫 변경';

  @override
  String get botsPetHideHour => '1시간 동안 숨기기';

  @override
  String get botsPetSettings => '펫 설정';

  @override
  String get botsPetDeepy => 'Deepy 작은 고래';

  @override
  String get botsPetWhaleGirl => '고래 소녀';

  @override
  String get botsPetPinkFish => '분홍 물고기';

  @override
  String get botsPetNone => '표시 안 함';

  @override
  String get botsPets => '펫';

  @override
  String get botsPetSource => 'DSH-TUI 제공';

  @override
  String get botsPetImport => '가져오기';

  @override
  String get botsPetImportHint =>
      '나만의 픽셀 펫을 불러올 수 있어요. pack.json과 PNG 프레임 시트가 담긴 ZIP 파일이며 형식은 저장소의 docs/design/pets.md를 참고하세요. 가져온 펫을 길게 눌러 삭제할 수 있어요.';

  @override
  String get botsPetMake => 'AI로 펫 만들기';

  @override
  String get botsPetMakeSubtitle => 'GIF, 스티커, 테마를 펫 팩으로 변환해요';

  @override
  String botsPetImportDone(String name) {
    return '\'$name\' 펫이 도착했어요';
  }

  @override
  String botsPetCodexTitle(String name) {
    return '\'$name\' 펫을 Codex 펫에서 변환했어요';
  }

  @override
  String get botsPetCodexBody => '대부분 그대로 옮겨졌지만 몇 가지는 조금 다르게 동작해요:';

  @override
  String get botsPetCodexOk => '확인';

  @override
  String get botsPetCodexLoops => 'Codex처럼 몇 번 돌고 대기로 돌아가지 않고 상태가 바뀔 때까지 계속 반복해요';

  @override
  String get botsPetCodexRoamLeft => '왼쪽으로 걷기는 오른쪽으로 걷기 행을 좌우 반전해 사용해요';

  @override
  String get botsPetCodexDrag => '드래그할 때는 항상 오른쪽을 보는 행을 사용해요';

  @override
  String get botsPetCodexSleep => '잠잘 때는 대기 상태의 첫 프레임을 표시해요';

  @override
  String get botsPetCodexLook => '각 방향을 바라보는 칸은 사용하지 않아요';

  @override
  String get botsPetCodexWebp => 'WebP 시트를 PNG로 변환했어요';

  @override
  String get botsPetCodexCustomTracks => '사용자 지정 동작 행은 특정 상태에 연결되지 않았어요';

  @override
  String get botsPetCodexFps => '프레임 속도를 밀리초로 환산하면서 정수로 반올림했어요';

  @override
  String get botsPetCodexOneShot => '한 번만 재생되는 동작이 끝난 뒤 돌아갈 상태는 DSH가 결정해요';

  @override
  String get botsPetCodexMissingAuthor => '팩에 제작자 정보가 없어요';

  @override
  String get botsPetCodexMissingLicense => '팩에 라이선스 정보가 없어요';

  @override
  String get botsPetCodexMissingSource => '팩에 출처 정보가 없어요';

  @override
  String botsPetImportReplaced(String name) {
    return '\'$name\' 펫을 새 버전으로 교체했어요';
  }

  @override
  String get botsPetImportNotZip => 'ZIP 파일이 아니에요';

  @override
  String get botsPetImportNoPack => 'ZIP 안에 pack.json이 없어요';

  @override
  String botsPetImportBadPack(String detail) {
    return 'pack.json에 문제가 있어요: $detail';
  }

  @override
  String botsPetImportMissingSheet(String name) {
    return 'ZIP 안에 프레임 시트 $name이(가) 빠져 있어요';
  }

  @override
  String botsPetImportBadSheet(String name) {
    return '프레임 시트가 올바르지 않아요: $name (완전한 PNG, 한 변 최대 4096픽셀, 모든 프레임이 이미지 안에 있어야 해요)';
  }

  @override
  String get botsPetImportTooLarge => '이 펫 팩은 너무 커요';

  @override
  String get botsPetImportStorage => '기기에 저장하지 못했어요. 다시 시도해 주세요';

  @override
  String botsPetRemoveTitle(String name) {
    return '\'$name\' 펫을 삭제할까요?';
  }

  @override
  String get botsPetRemoveBody => '삭제한 뒤에도 나중에 다시 가져올 수 있어요.';

  @override
  String botsPetRemoveFailed(String name) {
    return '\'$name\' 펫을 삭제하지 못했어요. 다시 시도해 주세요';
  }

  @override
  String get botsPetSize => '크기';

  @override
  String get botsPetCustomSize => '사용자 지정 크기';

  @override
  String get botsPetQuiet => '조용한 모드';

  @override
  String get botsPetQuietSubtitle => '말풍선 없이 동작만 표시해요';

  @override
  String get botsPetShowNow => '지금 표시';

  @override
  String botsPetHiddenUntil(String time) {
    return '$time까지 숨김';
  }

  @override
  String get botsKeyEsc => 'Esc 전송';

  @override
  String get botsKeyTab => 'Tab 전송';

  @override
  String get botsKeyLeft => '왼쪽';

  @override
  String get botsKeyUp => '위';

  @override
  String get botsKeyDown => '아래';

  @override
  String get botsKeyRight => '오른쪽';

  @override
  String get botsKeyPipe => '파이프(|)';

  @override
  String get botsKeyTilde => '물결표(~)';

  @override
  String get botsKeySlash => '슬래시(/)';

  @override
  String get botsKeyDash => '하이픈(-)';

  @override
  String get botsTerminal => '터미널';

  @override
  String get botsTerminalShowKeyboard => '키보드 열기';

  @override
  String get botsTerminalRename => '터미널 이름 변경';

  @override
  String get botsTerminalName => '터미널 이름';

  @override
  String get botsTerminalRenameFailed => '이름을 바꾸지 못했어요';

  @override
  String botsTerminalCloseNamed(String title) {
    return '\'$title\' 터미널을 닫을까요?';
  }

  @override
  String get botsTerminalCloseBody => '안에서 실행 중인 프로세스가 종료돼요';

  @override
  String get botsTerminalUnsupported => '이 연결에서는 터미널을 사용할 수 없어요';

  @override
  String get botsTerminalSupportedHosts => '이 기기, SSH 호스트 또는 Remote 컴퓨터에서 사용할 수 있어요';

  @override
  String get botsTerminalOpening => '터미널 여는 중…';

  @override
  String get botsTerminalNone => '열린 터미널이 없어요';

  @override
  String get botsTerminalNew => '새 터미널';

  @override
  String get botsTerminalClose => '터미널 닫기';

  @override
  String get botsTerminalChooseShell => 'Shell 선택';

  @override
  String get botsTerminalShellFailed => 'Shell 목록을 불러오지 못했어요';

  @override
  String get botsTerminalReading => '불러오는 중…';

  @override
  String get botsTerminalDefaultShell => '기본 Shell';

  @override
  String get botsTerminalOtherDevice => '다른 기기에서 입력 중이에요';

  @override
  String get botsTerminalTakeOver => '제어권 가져오기';

  @override
  String get botsTerminalStarting => '시작 중…';

  @override
  String get botsTerminalConnecting => '연결 중…';

  @override
  String get botsTerminalDisconnected => '연결이 끊어졌어요';

  @override
  String get botsTerminalReconnect => '다시 연결';

  @override
  String get botsTerminalEnded => '종료됨';

  @override
  String botsTerminalExitCode(int code) {
    return '종료됨 · 종료 코드 $code';
  }

  @override
  String get botsTerminalGone => '이 터미널은 더 이상 존재하지 않아요';

  @override
  String get botsTerminalLimit => '먼저 사용하지 않는 터미널을 닫아 주세요';

  @override
  String get botsToolWorkingRun => '명령 실행 중';

  @override
  String botsToolApprovalRun(String name) {
    return '$name이(가) 명령을 실행하려 해요';
  }

  @override
  String get botsToolWorkingRead => '파일 보는 중';

  @override
  String botsToolApprovalRead(String name) {
    return '$name이(가) 파일을 보려 해요';
  }

  @override
  String get botsToolWorkingEdit => '파일 수정 중';

  @override
  String botsToolApprovalEdit(String name) {
    return '$name이(가) 파일을 수정하려 해요';
  }

  @override
  String get botsToolWorkingSearch => '웹 검색 중';

  @override
  String botsToolApprovalSearch(String name) {
    return '$name이(가) 웹을 검색하려 해요';
  }

  @override
  String get botsToolWorkingBrowse => '웹페이지 보는 중';

  @override
  String botsToolApprovalBrowse(String name) {
    return '$name이(가) 웹페이지를 보려 해요';
  }

  @override
  String get botsToolWorkingMessage => '다른 봇에게 연락 중';

  @override
  String botsToolApprovalMessage(String name) {
    return '$name이(가) 다른 봇에게 연락하려 해요';
  }

  @override
  String get botsToolWorkingGroup => '그룹에서 대화 중';

  @override
  String botsToolApprovalGroup(String name) {
    return '$name이(가) 그룹에서 대화하려 해요';
  }

  @override
  String get botsToolWorkingMemory => '기억 정리 중';

  @override
  String botsToolApprovalMemory(String name) {
    return '$name이(가) 기억을 정리하려 해요';
  }

  @override
  String get botsToolWorkingRecall => '기록 살펴보는 중';

  @override
  String botsToolApprovalRecall(String name) {
    return '$name이(가) 기록을 살펴보려 해요';
  }

  @override
  String get botsToolWorkingTeam => '팀 조율 중';

  @override
  String botsToolApprovalTeam(String name) {
    return '$name이(가) 팀을 조율하려 해요';
  }

  @override
  String get botsToolWorkingAsk => '질문 준비 중';

  @override
  String botsToolApprovalAsk(String name) {
    return '$name이(가) 질문하려 해요';
  }

  @override
  String get botsToolWorkingWork => '작업 중';

  @override
  String botsToolApprovalWork(String name) {
    return '$name이(가) 작업하려 해요';
  }

  @override
  String get botsEveryone => '모두';

  @override
  String get botsActivelyRunning => '실행 중';

  @override
  String get botsListSeparator => ', ';

  @override
  String get botsNameSeparator => ', ';

  @override
  String get botsGlyphSubagent => '서브 에이전트';

  @override
  String get botsGlyphWebSearch => '웹 검색';

  @override
  String botsSenderPreview(String name, String preview) {
    return '$name: $preview';
  }

  @override
  String botsAgentSemantics(String title, String state) {
    return '$title, $state';
  }

  @override
  String botsViewMetric(Object label, Object value) {
    return '$label: $value';
  }

  @override
  String get botsEffortXhigh => '매우 높음';

  @override
  String get botsRelayLimit => '봇 상호 호출 한도';

  @override
  String get botsRelayLimitHint =>
      '마지막 사용자 발언 이후 봇끼리 서로 호출한 횟수가 이 값에 도달하면 일시 중지해요. 1~200 사이의 정수를 입력하거나 비워 두어 기본값을 사용하세요.';

  @override
  String botsRelayLimitDefault(int count) {
    return '기본값: $count';
  }

  @override
  String get botsRelayLimitInvalid => '1~200 사이의 정수를 입력해 주세요';

  @override
  String get botsRelayLimitRestore => '기본값 복원';

  @override
  String get botsRelayLimitConnectionChanged => '연결이 변경되었어요. 창을 닫고 다시 열어 주세요.';

  @override
  String get botsMobileUnsupportedTitle => 'DS Bot은 아직 모바일을 지원하지 않아요';

  @override
  String get botsMobileApiRequired => '우선 DSH Web에서 사용해 주세요';

  @override
  String get botsMobileApiMissing => '모바일에서는 아직 지원하지 않아요. 우선 DSH Web에서 사용해 주세요';

  @override
  String get botsCreationConnectionChanged => '연결이 변경되었어요. 현재 호스트에서 만들려면 생성 페이지를 다시 열어 주세요.';

  @override
  String get botsTeamModeOff => '이 채팅에서는 팀 모드가 꺼져 있어요';

  @override
  String get botsTeamModeHint => '켜면 메인 에이전트가 팀원을 모집해 하나의 작업 보드를 공유하며 분업할 수 있어요.';

  @override
  String get botsTeamModeKept => '이전 팀원과 작업은 그대로 남아 있어요.';

  @override
  String get botsTeamModeOn => '팀 모드 켜기';

  @override
  String get botsTeamModeTurnOff => '팀 모드 끄기';

  @override
  String get botsTeamModeOffDone => '팀 모드를 껐어요. 팀원과 작업은 그대로 남아 있어요';

  @override
  String get botsTeamModeFailed => '전환하지 못했어요. 다시 시도해 주세요';

  @override
  String get botsTeamModeUnsupported => '이 연결에서는 아직 팀 모드를 전환할 수 없어요';

  @override
  String get brandXiaomi => '샤오미 / Redmi';

  @override
  String get brandHuawei => '화웨이';

  @override
  String get brandHonor => '아너';

  @override
  String get brandOppo => 'OPPO / OnePlus / realme';

  @override
  String get brandSamsung => '삼성';

  @override
  String get brandVivoOs => 'vivo / iQOO (OriginOS)';

  @override
  String get brandXiaomiOs => '샤오미 / Redmi (HyperOS, MIUI)';

  @override
  String get brandHuaweiOs => '화웨이 / 아너 (HarmonyOS, MagicOS)';

  @override
  String get brandOppoOs => 'OPPO / OnePlus / realme (ColorOS)';

  @override
  String get brandSamsungOs => '삼성 (One UI)';

  @override
  String get brandZhihu => '즈후 (Zhihu)';

  @override
  String get catalogCurrentChat => '현재 채팅';

  @override
  String get catalogChatDetails => '채팅 상세';

  @override
  String get catalogChatDetailsSummary => '실행 흐름, 변경 사항 및 진행 상태';

  @override
  String get catalogArtifacts => '생성된 파일';

  @override
  String get catalogArtifactsSummary => '미리보기, 공유 및 저장';

  @override
  String get catalogFiles => '파일';

  @override
  String get catalogFilesSummary => '탐색 및 미리보기';

  @override
  String get catalogTerminal => '터미널';

  @override
  String get catalogTerminalSummary => '워크스페이스 터미널';

  @override
  String get catalogExport => '채팅 로그 내보내기';

  @override
  String get catalogExportSummary => 'ZIP 파일로 저장';

  @override
  String get catalogJobs => '백그라운드 작업';

  @override
  String get catalogJobsSummary => '출력 보기 및 중지';

  @override
  String get catalogPlanGoal => '계획 및 목표';

  @override
  String get catalogPlanGoalSummary => '목표, 계획 및 할 일';

  @override
  String get catalogSkills => '스킬';

  @override
  String get catalogSkillsSummary => '채팅에서 스킬 사용';

  @override
  String get catalogSubagents => '서브 에이전트';

  @override
  String get catalogSubagentsSummary => '계보와 상태 확인, 눌러서 대화 이어가기';

  @override
  String get catalogReference => '파일 및 채팅 참조';

  @override
  String get catalogReferenceSummary => '입력창에서 @로 참조';

  @override
  String get catalogAutomationSection => '자동화';

  @override
  String get catalogSchedules => '자동화 작업';

  @override
  String get catalogSchedulesSummary => '예약 및 반복 작업';

  @override
  String get catalogAgentModelsSection => '에이전트 및 모델';

  @override
  String get catalogPermission => '권한';

  @override
  String get catalogPermissionSummary => '실행 전 확인 여부 설정';

  @override
  String get catalogAgentPresets => '에이전트 프리셋';

  @override
  String get catalogAgentPresetsSummary => '새 채팅의 동작 방식';

  @override
  String get catalogModels => '모델';

  @override
  String get catalogModelsSummary => '구독 및 커스텀 제공업체';

  @override
  String get catalogSubagentSettings => '서브 에이전트 설정';

  @override
  String get catalogSubagentSettingsSummary => '깊이, 병렬 수 및 모델';

  @override
  String get catalogAgentLoop => '에이전트 루프';

  @override
  String get catalogAgentLoopSummary => '도구 병렬 실행 상한';

  @override
  String get catalogShellSettings => '명령 실행';

  @override
  String get catalogShellSettingsSummary => '시간 초과 및 출력 상한';

  @override
  String get catalogWebSearch => '웹 검색';

  @override
  String get catalogWebSearchSummary => '검색 서비스 및 예산';

  @override
  String get catalogPlugins => '플러그인';

  @override
  String get catalogPluginsSummary => '설치된 플러그인 및 마켓';

  @override
  String get catalogPluginInventory => '플러그인 목록';

  @override
  String get catalogPluginInventorySummary => '불러온 모든 플러그인';

  @override
  String get catalogCordisSummary => '플러그인이 만든 동적 패널';

  @override
  String get catalogAgentTeam => '에이전트 팀';

  @override
  String get catalogAgentTeamSummary => '멤버, 작업 보드 및 메시지';

  @override
  String get catalogCotTranslation => '사고 과정 번역';

  @override
  String get catalogCotTranslationSummary => '사고 과정을 펼친 뒤 \'번역\' 탭하기';

  @override
  String get catalogVoiceInput => '음성 입력';

  @override
  String get catalogVoiceInputSummary => '입력창의 마이크 버튼';

  @override
  String get catalogCommunitySharingSection => '커뮤니티 및 공유';

  @override
  String get catalogForum => '포럼';

  @override
  String get catalogForumSummary => '질문, 공유 및 소통';

  @override
  String get catalogCommunity => '커뮤니티';

  @override
  String get catalogCommunitySummary => '추천 콘텐츠 및 그룹 채팅';

  @override
  String get catalogBotSummary => '봇 팀 및 그룹 채팅';

  @override
  String get catalogShareProfile => '구성 공유';

  @override
  String get catalogShareProfileSummary => '플러그인, 설정 및 스킬';

  @override
  String get catalogHostsSettingsSection => '호스트 및 설정';

  @override
  String get catalogSearch => '채팅 검색';

  @override
  String get catalogSearchSummary => '제목과 본문으로 찾기';

  @override
  String get catalogNotifications => '알림';

  @override
  String get catalogNotificationsSummary => '완료 및 승인 대기 알림';

  @override
  String get catalogWorkspaces => '워크스페이스';

  @override
  String get catalogWorkspacesSummary => '폴더 추가 및 전환';

  @override
  String get catalogGeneral => '일반 설정';

  @override
  String get catalogGeneralSummary => '화면, 전송 및 로그 업로드';

  @override
  String get catalogAccount => '계정 및 잔액';

  @override
  String get catalogAccountSummary => '로그인, 잔액 및 충전';

  @override
  String get catalogRemoteSummary => '컴퓨터 또는 서버 연결';

  @override
  String get catalogPhoneControl => '휴대폰 제어';

  @override
  String get catalogPhoneControlSummary => '화면을 보고 대신 조작';

  @override
  String get catalogEngine => '로컬 엔진';

  @override
  String get catalogEngineSummary => '로컬 엔진 상태 및 로그';

  @override
  String get catalogDiagnostics => '진단';

  @override
  String get catalogDiagnosticsSummary => '진단 패키지 내보내기';

  @override
  String get catalogWebSummary => 'DSH 공식 인터페이스';

  @override
  String get catalogPluginPanel => '플러그인 패널';

  @override
  String get catalogHostPluginMissing => '이 호스트에는 해당 플러그인이 없어요';

  @override
  String get catalogAllFeatures => '모든 기능';

  @override
  String get catalogAllFeaturesSubtitle => 'DSH Web의 기능을 여기에서도 모두 쓸 수 있어요';

  @override
  String get catalogOpenChatFirst => '먼저 채팅을 열어 주세요';

  @override
  String get catalogNoOpenChat => '열려 있는 채팅이 없어요';

  @override
  String get catalogOpenChat => '현재 열린 채팅';

  @override
  String get catalogOpenOrCreateChat => '먼저 채팅에서 대화를 열거나 새로 시작해 주세요';

  @override
  String get catalogCordisHostClient => '백엔드 및 인터페이스';

  @override
  String get catalogCordisHostOnly => '백엔드 전용';

  @override
  String get catalogCordisClientOnly => '인터페이스 전용';

  @override
  String get catalogCordisPluginGone => '플러그인이 이미 사라졌어요';

  @override
  String get catalogCordisStopFailed => '중지하지 못했어요';

  @override
  String get catalogCordisRemoveOne => '실행을 중지하고 삭제해요.';

  @override
  String get catalogCordisRemove => '제거';

  @override
  String get catalogCordisRemoved => '제거됨';

  @override
  String get catalogCordisRemoveFailed => '제거하지 못했어요';

  @override
  String get catalogCordisChat => '소속 채팅';

  @override
  String get catalogCordisMakeup => '구성';

  @override
  String get catalogCordisStopping => '중지하는 중…';

  @override
  String get catalogCordisRemoving => '제거하는 중…';

  @override
  String get catalogSeatGone => '플러그인을 더 이상 사용할 수 없어요';

  @override
  String catalogCordisRemoveTitle(String name) {
    return '\'$name\' 제거할까요?';
  }

  @override
  String catalogCordisRemoveVersions(int versions) {
    String _temp0 = intl.Intl.pluralLogic(
      versions,
      locale: localeName,
      other: '실행을 중지하고 $versions개 버전을 모두 삭제해요.',
      one: '실행을 중지하고 1개 버전을 삭제해요.',
    );
    return '$_temp0';
  }

  @override
  String catalogCordisVersionCount(int count) {
    return '$count개';
  }

  @override
  String get catalogToolsSection => '도구';

  @override
  String get catalogAllSettings => '모든 설정';

  @override
  String get diagnosticsForAi => 'AI에게 진단 보여주기';

  @override
  String get diagnosticsForAiHint => '환경 스냅샷을 엔진에 저장해 AI가 직접 읽게 해요';

  @override
  String get diagnosticsForAiDone => '진단 정보를 저장했어요. AI에게 \'진단 확인해 줘\'라고 물어보세요';

  @override
  String get diagnosticsForAiFailed => '저장하지 못했어요: 로컬 런타임이 아직 설치되지 않았어요';

  @override
  String get chatBackgroundTaskNotice => '백그라운드 작업 알림';

  @override
  String get chatBackgroundTaskMessage => '백그라운드 작업 메시지';

  @override
  String chatHeaderJobs(int count) {
    return '백그라운드 작업 $count개';
  }

  @override
  String get chatDeclineQuestion => '건너뛰기';

  @override
  String get chatChats => '채팅 목록';

  @override
  String get chatViewChatDetails => '채팅 정보 보기';

  @override
  String get chatUnsent => '전송되지 않음';

  @override
  String get chatFailedSubmission => '전송 실패 · 입력 유지됨';

  @override
  String get chatEditFailedSubmission => '수정 후 다시 보내기';

  @override
  String get chatErrReasoningEffortUnsupported => '현재 모델은 이 추론 깊이를 지원하지 않아요. 깊이를 바꾸거나 모델을 전환해 주세요';

  @override
  String get chatSteerNextStep => '개입 · 다음 단계에 적용';

  @override
  String get chatQueuedAfterTurn => '대기 중 · 이번 턴 후 전송';

  @override
  String get chatSteering => '개입 전송 중';

  @override
  String get chatQueued => '대기 중';

  @override
  String get chatStoppingTurn => '이번 턴 중지 중';

  @override
  String get chatSending => '전송 중';

  @override
  String get chatSendNow => '지금 보내기';

  @override
  String get chatSwitchToSteer => '개입으로 전환';

  @override
  String get chatWithdraw => '되돌리기';

  @override
  String get chatContinuedInNewChat => '새 채팅에서 계속했어요';

  @override
  String get chatReadOriginalImageFailed => '원본 이미지를 읽지 못했어요. 다시 시도해 주세요';

  @override
  String get chatRegenerateFailed => '다시 생성하지 못했어요';

  @override
  String get chatRegeneratedInNewChat => '응답 다시 생성 중';

  @override
  String get chatRegenerateQueueUnknown => '새 채팅으로 대기 메시지가 넘어갔는지 확인하지 못해 입력창에 질문을 돌려놓았어요. 확인 후 보내 주세요';

  @override
  String get chatOpenedInNewChatReattach => '보내면 새 버전으로 저장돼요. 첨부 파일은 다시 추가해 주세요';

  @override
  String get chatOpenedInNewChat => '편집 중이에요. 보내면 새 버전으로 저장돼요';

  @override
  String chatForkQueuedLeft(String message, int left) {
    return '$message (대기 메시지 $left개는 가져오지 못함)';
  }

  @override
  String get chatReturnToOriginal => '원래 채팅으로 돌아가기';

  @override
  String chatWaitingCount(int count) {
    return '승인 대기 $count건';
  }

  @override
  String chatWaitingBackToBottom(int count) {
    return '승인 대기 $count건, 맨 아래로';
  }

  @override
  String get chatBackToBottom => '맨 아래로';

  @override
  String get chatCreateFailed => '새 채팅을 만들지 못했어요';

  @override
  String chatPresetFallback(String missing, String used) {
    return '\'$missing\' 프리셋이 로드되지 않아 이번 채팅은 \'$used\' 프리셋으로 시작해요';
  }

  @override
  String chatPresetFallbackNoDefault(String used) {
    return '기본 프리셋이 설정되지 않아 이번 채팅은 \'$used\' 프리셋으로 시작해요';
  }

  @override
  String get chatSendMode => '전송 방식';

  @override
  String get chatSteer => '개입';

  @override
  String get chatSteerHint => '중단하지 않고 다음 단계에서 AI가 확인해요';

  @override
  String get chatInterruptAndSend => '중단하고 보내기';

  @override
  String get chatInterruptHint => '현재 작업을 멈추고 이 메시지부터 처리해요';

  @override
  String get chatQueue => '대기열';

  @override
  String get chatQueueHint => '이번 턴이 끝난 뒤 전송해요';

  @override
  String get chatDictateMore => '이어서 말하기';

  @override
  String get chatDictateMoreHint => '말한 내용을 초안에 덧붙여요';

  @override
  String chatKeyContextSemantics(String percent) {
    return '컨텍스트 $percent 사용됨';
  }

  @override
  String get chatWithdrawnEditable => '되돌렸어요. 수정한 뒤 다시 보낼 수 있어요';

  @override
  String get chatWithdrawn => '되돌림';

  @override
  String chatAttachmentLimit(int count) {
    return '메시지당 최대 $count개까지 첨부할 수 있어요';
  }

  @override
  String get chatAttachmentPermission => '권한이 필요해요. 시스템 설정에서 허용해 주세요';

  @override
  String get chatOpenAttachmentFailed => '첨부 파일을 열지 못했어요';

  @override
  String get chatReadFailed => '읽지 못했어요';

  @override
  String get chatReadImageFailed => '이미지를 읽지 못했어요';

  @override
  String get chatOpenChatFirst => '먼저 채팅을 열어 주세요';

  @override
  String get chatTurnCompleted => '이번 턴이 완료되었어요';

  @override
  String get chatTurnError => '이번 턴에서 오류가 발생했어요';

  @override
  String get chatAnswerHint => '답변 입력…';

  @override
  String get chatAnswerMode => '텍스트를 보내면 대기 중인 질문에 답변해요';

  @override
  String get chatMessageMode => '새 메시지 보내기';

  @override
  String get chatQuestionAnswered => '답변 완료';

  @override
  String get chatStarting => '시작 중';

  @override
  String get chatConnecting => '연결 중';

  @override
  String get chatDisconnected => '연결 끊김';

  @override
  String get chatReconnecting => '다시 연결 중';

  @override
  String get chatGenerating => '생성 중';

  @override
  String get chatGoToSettings => '설정 열기';

  @override
  String get chatListeningEllipsis => '듣는 중…';

  @override
  String get chatTranscribingEllipsis => '변환 중…';

  @override
  String get chatConnectToSend => '엔진에 연결하면 메시지를 보낼 수 있어요';

  @override
  String get chatGeneratingSteerHint => '생성 중 · 바로 개입 메시지 입력 가능';

  @override
  String get chatComposerHint => 'DSH에게 메시지 보내기…';

  @override
  String get chatStopGenerating => '생성 중지';

  @override
  String get chatVoiceInput => '음성 입력';

  @override
  String get chatStopVoiceInput => '음성 입력 중지';

  @override
  String get chatGoal => '목표';

  @override
  String get chatGoalActions => '목표 작업';

  @override
  String get chatGoalBlocked => '차단됨';

  @override
  String chatGoalRoundLimit(int rounds, int max) {
    return '$rounds / $max 라운드';
  }

  @override
  String chatGoalRound(int rounds) {
    return '$rounds 라운드';
  }

  @override
  String get chatEditGoal => '목표 편집';

  @override
  String get chatPauseGoal => '일시 중지';

  @override
  String get chatPauseGoalHint => '자동 진행 잠시 멈추기';

  @override
  String get chatResumeGoal => '재개';

  @override
  String get chatResumeGoalHint => '자동 진행 이어가기';

  @override
  String get chatClearGoal => '목표 지우기';

  @override
  String get chatGoalHint => '어떤 목표를 달성하고 싶나요?';

  @override
  String get chatClearGoalTitle => '목표를 지울까요?';

  @override
  String chatTodoCurrent(String content) {
    return '진행 중: $content';
  }

  @override
  String chatTodoNext(String content) {
    return '다음: $content';
  }

  @override
  String get chatTodoAllDone => '모두 완료';

  @override
  String chatTodoSemantics(String count, String label) {
    return '할 일 $count, $label';
  }

  @override
  String get chatCollapseTodos => '목록 접기';

  @override
  String get chatExpandTodos => '목록 펼치기';

  @override
  String chatDockFolded(int count) {
    return '상태 바 $count개 접힘';
  }

  @override
  String get chatDockSpread => '펼치기';

  @override
  String get chatDockFold => '상태 바 접기';

  @override
  String get chatDockNext => '다음 카드';

  @override
  String get chatDockPrevious => '이전 카드';

  @override
  String get chatTodoNotStarted => '시작 전';

  @override
  String get chatFile => '파일';

  @override
  String get chatFolder => '폴더';

  @override
  String get chatChat => '채팅';

  @override
  String get chatSubagent => '서브 에이전트';

  @override
  String get chatRecent => '최근';

  @override
  String get chatMentionSearching => '찾는 중…';

  @override
  String get chatMentionNoFiles => '일치하는 파일이 없어요';

  @override
  String get chatMentionNoMatches => '일치하는 파일이나 채팅이 없어요';

  @override
  String get chatQuote => '인용';

  @override
  String get chatOpenFolder => '폴더 열기';

  @override
  String get chatJustNow => '방금 전';

  @override
  String chatMentionAgeMinutes(int count) {
    return '$count분';
  }

  @override
  String chatMentionAgeHours(int count) {
    return '$count시간';
  }

  @override
  String chatMentionAgeDays(int count) {
    return '$count일';
  }

  @override
  String chatMentionAgeMonths(int count) {
    return '$count개월';
  }

  @override
  String chatMentionAgeYears(int count) {
    return '$count년';
  }

  @override
  String get chatMermaidChart => 'Mermaid 차트';

  @override
  String get chatPreview => '미리보기';

  @override
  String get chatUnwrapLines => '줄바꿈 끄기';

  @override
  String get chatWrapLines => '자동 줄바꿈';

  @override
  String get chatAlertNote => '참고';

  @override
  String get chatAlertTip => '팁';

  @override
  String get chatAlertImportant => '중요';

  @override
  String get chatAlertWarning => '경고';

  @override
  String get chatAlertCaution => '주의';

  @override
  String get chatImage => '이미지';

  @override
  String get chatImageNotFound => '이미지를 찾을 수 없어요';

  @override
  String get chatImageOffline => 'DSH에 연결되지 않았어요';

  @override
  String get chatImageTooLarge => '이미지가 너무 커요';

  @override
  String get chatImageReadFailed => '파일을 읽을 수 없어요';

  @override
  String get chatImageDisplayFailed => '표시할 수 없어요';

  @override
  String get chatImageTapToView => '눌러서 보기';

  @override
  String get chatImageTapToRetry => '눌러서 다시 시도';

  @override
  String get chatImageUnsupportedAddress => '지원하지 않는 주소예요';

  @override
  String get chatMermaidNeedsNetwork => '인터넷 연결이 필요해요';

  @override
  String get chatMermaidSyntaxError => '차트 문법에 오류가 있어요';

  @override
  String get chatChartPreview => '차트 미리보기';

  @override
  String get chatCopyCode => '코드 복사';

  @override
  String get chatChartClosed => '차트가 닫혔어요';

  @override
  String get chatVoiceMicrophoneFailed => '마이크를 열지 못했어요';

  @override
  String get chatVoicePermissionOff => '마이크 권한이 꺼져 있어요';

  @override
  String get chatVoicePermissionNeeded => '음성 입력을 사용하려면 마이크 권한이 필요해요';

  @override
  String get chatVoiceUnavailable => '이 기기에서는 음성 인식을 사용할 수 없어요';

  @override
  String get chatVoiceNotHeard => '잘 알아듣지 못했어요. 다시 말씀해 주세요';

  @override
  String get chatVoiceTranscriptionFailed => '이 음성을 텍스트로 변환하지 못했어요';

  @override
  String get chatVoiceNetworkFailed => '네트워크 상태가 좋지 않아 인식하지 못했어요';

  @override
  String get chatVoiceLanguageUnsupported => '아직 지원하지 않는 언어예요';

  @override
  String get chatVoiceMicrophoneBusy => '마이크가 다른 곳에서 사용 중이에요';

  @override
  String get chatVoiceBusy => '음성 인식이 바빠요. 잠시 후 다시 시도해 주세요';

  @override
  String get chatVoiceRecognitionFailed => '음성 인식 중 오류가 발생했어요';

  @override
  String get chatListening => '듣는 중';

  @override
  String get chatTranscribing => '변환 중';

  @override
  String get chatCancelVoiceInput => '음성 입력 취소';

  @override
  String get chatViewTurnTrace => '이번 턴 기록 보기';

  @override
  String chatTokensPerSecond(int count) {
    return '약 $count 토큰/초';
  }

  @override
  String get chatNoTokensStreaming => '출력되는 텍스트 없음';

  @override
  String chatCurrentStep(String step) {
    return '현재 단계 $step';
  }

  @override
  String chatTodoProgress(int done, int total) {
    return '할 일 진행 $done/$total';
  }

  @override
  String chatProgress(int done, int total) {
    return '진행 $done/$total';
  }

  @override
  String get chatApproveCommand => '이 명령을 실행할까요?';

  @override
  String get chatApproveWrite => '이 파일에 쓸까요?';

  @override
  String get chatApproveEdit => '이 파일을 수정할까요?';

  @override
  String get chatApproveWebpage => '이 웹페이지를 열까요?';

  @override
  String get chatApproveSearch => '웹을 검색할까요?';

  @override
  String chatApproveTool(String name) {
    return '\'$name\' 도구를 사용할까요?';
  }

  @override
  String get chatDecline => '거부';

  @override
  String get chatAllowOnce => '이번만 허용';

  @override
  String get chatAllowSimilar => '유사 작업 허용';

  @override
  String chatAllowSimilarRule(String rule) {
    return '유사 작업 허용 · $rule';
  }

  @override
  String get chatAllowSessionBypass => '이 채팅 모두 허용';

  @override
  String get chatAllowForChat => '이 채팅에서 모두 허용';

  @override
  String get chatSaveToDownloads => '\'다운로드\'에 저장';

  @override
  String get chatCopyPath => '경로 복사';

  @override
  String get chatOpenInDefaultApp => '기본 앱으로 열기';

  @override
  String get chatDownloadsFolderHint => '다운로드/DSH-Go 폴더';

  @override
  String chatSavedToDownloadsPath(String path) {
    return '다운로드/$path에 저장됨';
  }

  @override
  String chatSavedToPath(String path) {
    return '$path에 저장됨';
  }

  @override
  String chatDeliveredFiles(int count) {
    return '파일 $count개 전달됨';
  }

  @override
  String chatGeneratedFiles(int count) {
    return '파일 $count개 생성됨';
  }

  @override
  String chatAllFiles(int count) {
    return '전체 파일 $count개';
  }

  @override
  String get chatCollapseFileList => '파일 목록 접기';

  @override
  String chatExpandAllFiles(int count) {
    return '전체 파일 $count개 펼치기';
  }

  @override
  String get chatDownloading => '다운로드 중…';

  @override
  String chatDownloadingPercent(int percent) {
    return '다운로드 중… $percent%';
  }

  @override
  String get chatOpening => '여는 중…';

  @override
  String get chatSavingToDownloads => '\'다운로드\'에 저장 중…';

  @override
  String get chatOpenInPhoneApp => '휴대폰 앱으로 열기';

  @override
  String get chatMoreActions => '더 많은 작업';

  @override
  String get chatAlreadyInDownloads => '이미 휴대폰의 \'다운로드\' 폴더에 있어요';

  @override
  String get chatArtifactCopyPathOnly => '이 연결에서는 파일을 읽을 수 없어 경로 복사만 가능해요';

  @override
  String get chatReplying => '답변 중';

  @override
  String get chatInterrupted => '중단됨';

  @override
  String get chatGallery => '앨범';

  @override
  String get chatTakePhoto => '사진 촬영';

  @override
  String get chatAddAttachment => '이미지 또는 파일 추가';

  @override
  String chatRemoveAttachment(String name) {
    return '\'$name\' 제거';
  }

  @override
  String get chatAutoApproveCommands => '명령 자동 허용';

  @override
  String get chatAutoApproving => '자동 허용 중';

  @override
  String chatViewMoreChanges(int count) {
    return '변경 내용 보기, 파일 $count개 더 있음';
  }

  @override
  String get chatViewChanges => '변경 내용 보기';

  @override
  String chatChangedFiles(int count) {
    return '파일 $count개 변경됨';
  }

  @override
  String chatMoreFiles(int count) {
    return '파일 $count개 더 있음';
  }

  @override
  String chatFileChangeSemantics(String path, int added, int removed) {
    return '$path, $added줄 추가, $removed줄 삭제';
  }

  @override
  String get chatNewFileSuffix => '  새 파일';

  @override
  String get chatPathCopied => '경로를 복사했어요';

  @override
  String chatCommandCompacted(int count, String tokens) {
    return '이전 기록 $count건 압축됨 (약 $tokens 토큰)';
  }

  @override
  String chatCommandPermissionChanged(String name) {
    return '$name(으)로 전환했어요';
  }

  @override
  String chatCommandCurrentPermission(String name) {
    return '현재 권한: $name';
  }

  @override
  String get chatCommandUnknownPermission => '존재하지 않는 권한 프리셋이에요';

  @override
  String get chatCommandFeedbackRequired => '피드백 내용을 입력한 뒤 보내 주세요';

  @override
  String get chatCommandFeedbackSubmitted => '피드백을 제출했어요';

  @override
  String get chatCommandNothingToCompact => '아직 압축할 내용이 없어요';

  @override
  String get chatCommandCompactionCancelled => '압축을 취소했어요';

  @override
  String get chatCommandCompactionRunning => '컨텍스트 압축 중…';

  @override
  String get chatCommandCompactionCancelling => '압축 취소 중, 호스트 응답 대기 중…';

  @override
  String get chatCommandCompactionUnconfirmed => '지금은 압축 상태를 확인할 수 없어요.';

  @override
  String get chatCommandCompactionPrevious => '이전 결과를 확인하지 못했어요. 먼저 채팅을 확인해 주세요.';

  @override
  String get chatCommandCompactionCheck => '상태 확인';

  @override
  String get chatCommandCompactionResume => '재개';

  @override
  String get chatCommandCompactionStorage => '압축 요청을 저장하지 못해 제출하지 않았어요.';

  @override
  String get chatCommandCompactionBusy => '바쁜 상태예요. 잠시 후 다시 압축해 주세요.';

  @override
  String get chatCommandCompactedSaveFailed => '압축은 되었지만 저장하지 못했어요';

  @override
  String get chatCommandCompactUsage => '/compact 명령은 인수를 받지 않아요';

  @override
  String get chatCommandHistoryChanged => '채팅 내용이 바뀌었어요. 다시 시도해 주세요.';

  @override
  String get chatCommandCompactionFailed => '압축하지 못했어요. 다시 시도해 주세요.';

  @override
  String get chatCommandCompactionIncomplete => '압축이 완료되지 않았어요. 채팅을 확인해 주세요.';

  @override
  String get chatCommandPlanEnabled => '계획 모드 켜짐';

  @override
  String get chatCommandPlanEnabling => '다음 단계부터 계획 모드로 들어가요';

  @override
  String get chatCommandPlanDisabled => '계획 모드 꺼짐';

  @override
  String get chatCommandPlanDisabling => '다음 단계부터 계획 모드를 끝내요';

  @override
  String get chatCommandPlanCancelled => '계획 모드 진입을 취소했어요';

  @override
  String get chatCommandPlanInactive => '현재 계획 모드가 꺼져 있어요';

  @override
  String get chatCommandPlanNoAttachments => '계획 모드를 나갈 때는 파일을 첨부할 수 없어요';

  @override
  String get chatCommandNoGoal => '아직 목표가 없어요';

  @override
  String get chatCommandGoalRequired => '새 목표를 입력한 뒤 보내 주세요';

  @override
  String get chatCommandGoalAttachments => '첨부 파일은 목표와 함께 보내야 해요';

  @override
  String get chatCommandGoalCleared => '목표를 지웠어요';

  @override
  String get chatCommandGoalInvalid => '지금은 실행할 수 없어요. 목표를 확인해 주세요';

  @override
  String get chatCommandGoalExists => '이미 목표가 있어요. 편집하거나 지운 뒤 새로 설정해 주세요';

  @override
  String get chatCommandGoalCreated => '목표를 설정했어요';

  @override
  String get chatCommandGoalUpdated => '목표를 업데이트했어요';

  @override
  String get chatCommandGoalPaused => '목표를 일시 중지했어요';

  @override
  String get chatCommandGoalResumed => '목표를 재개했어요';

  @override
  String get chatCommandCurrentGoal => '현재 목표';

  @override
  String get chatCommandGoalBlocked => '확인 필요';

  @override
  String chatCommandGoalSummary(String title, String objective, String status, int rounds, int max) {
    return '$title\n$objective\n$status · $rounds/$max 라운드';
  }

  @override
  String get chatCommandFailed => '실행에 실패했어요';

  @override
  String get chatImageStorageDenied => '저장소 권한이 꺼져 있어 저장하지 못했어요';

  @override
  String get chatImageCannotSave => '이 이미지는 저장할 수 없어요';

  @override
  String get chatImageDownloadFailed => '이미지를 내려받지 못했어요. 다시 시도해 주세요';

  @override
  String get chatImageSaveFailed => '저장하지 못했어요. 다시 시도해 주세요';

  @override
  String get chatImageSavedToPhotos => '앨범에 저장했어요';

  @override
  String get chatShareFailed => '공유 화면을 열지 못했어요';

  @override
  String get chatSubmit => '제출';

  @override
  String get chatSelectText => '텍스트 선택';

  @override
  String get chatRegenerate => '다시 답변';

  @override
  String get chatPreviousReplyVersion => '이전 답변 버전';

  @override
  String get chatNextReplyVersion => '다음 답변 버전';

  @override
  String get chatBranchFromHere => '여기서 분기';

  @override
  String get chatEditAndResend => '수정 후 다시 보내기';

  @override
  String get chatRegenerateHint => '원래 답변을 유지하면서 이 채팅 안에서 버전을 전환해요.';

  @override
  String get chatBranchHint => '새 채팅에서 이어가며 원래 채팅은 그대로 유지해요.';

  @override
  String get chatEditResendHint => '입력창에서 수정해 다시 보내면 새 버전이 추가돼요. 첨부 파일은 다시 추가해 주세요.';

  @override
  String get chatSaveToPhotos => '앨범에 저장';

  @override
  String get chatCopyAll => '모두 복사';

  @override
  String get chatRequestRetrying => '요청 실패, 다시 시도 중';

  @override
  String chatRequestRetryAttempt(int count) {
    return '요청 실패, 다시 시도 중 ($count회째)';
  }

  @override
  String chatRequestRetryLimit(int count, int max) {
    return '요청 실패, 다시 시도 중 ($count/$max)';
  }

  @override
  String chatSubscriptionExpired(String name) {
    return '$name 로그인이 만료되었어요';
  }

  @override
  String get chatProviderKeyMissing => '이 제공업체에 아직 API 키가 설정되지 않았어요';

  @override
  String get chatDeepSeekKeyMissing => '아직 DeepSeek API 키가 없어요';

  @override
  String get chatStillOnApiKeyChannel => '이 채팅은 아직 API 키 채널을 사용하고 있어요';

  @override
  String get chatUseDeepSeekAccount => 'DeepSeek 계정 사용';

  @override
  String get chatMovedToDeepSeekAccount => 'API 키가 없어 DeepSeek 계정으로 전환했어요';

  @override
  String get chatOutputLimitReached => '단일 출력 한도에 도달했어요';

  @override
  String get chatTurnBlocked => '이번 턴이 차단되었어요';

  @override
  String get chatTurnEngineRestarted => '이번 턴이 중단되었거나 다른 엔진 프로세스에서 실행 중이에요';

  @override
  String get chatSignInAgain => '다시 로그인';

  @override
  String chatQuestionsTitle(int count) {
    return '확인할 질문 $count개가 있어요';
  }

  @override
  String get chatOneQuestion => '확인할 질문이 있어요';

  @override
  String get chatMultipleChoices => '복수 선택 가능';

  @override
  String get chatCustomAnswer => '직접 답변';

  @override
  String get chatCustomAnswerHint => '답변을 입력해 주세요';

  @override
  String chatQuoteSemantics(String text) {
    return '인용: $text';
  }

  @override
  String get chatRemoveQuote => '인용 제거';

  @override
  String get chatReadOnlySubagent => '일회성 서브 에이전트 · 읽기 전용';

  @override
  String get chatThinkingActive => '추론 중';

  @override
  String get chatThinking => '추론';

  @override
  String get chatTranslate => '번역';

  @override
  String get chatTranslationUnavailable => '번역을 사용할 수 없어요';

  @override
  String get chatViewOriginal => '원문 보기';

  @override
  String get chatViewTranslation => '번역 보기';

  @override
  String get chatTranslating => '번역 중';

  @override
  String chatToolFailures(String label, int count) {
    return '$label, $count개 실패';
  }

  @override
  String get chatToolNeedsApproval => '실행하려면 승인이 필요해요';

  @override
  String get chatCommand => '명령';

  @override
  String chatToolLineRange(int first, int last) {
    return ' · $first⁠–⁠$last행';
  }

  @override
  String get chatParameters => '매개변수';

  @override
  String get chatOutput => '출력';

  @override
  String get chatResult => '결과';

  @override
  String get chatError => '오류';

  @override
  String get chatChanges => '변경 내용';

  @override
  String get chatContent => '내용';

  @override
  String get chatNoOutput => '출력 없음';

  @override
  String get chatSearchIncomplete => '일부 폴더를 읽지 못해 결과가 완전하지 않을 수 있어요';

  @override
  String get chatToolDeclined => '이 도구 호출을 거부했어요';

  @override
  String get chatToolRunning => '실행 중…';

  @override
  String get chatNoDetails => '세부 정보 없음';

  @override
  String chatOutputHiddenLines(int count, String shown) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '중간 $shown줄 생략');
    return '$_temp0';
  }

  @override
  String chatOutputHiddenChars(String count) {
    return '중간 $count자 생략';
  }

  @override
  String chatOutputSummary(int count, String lines, String chars) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '총 $lines줄');
    return '$_temp0 · $chars자';
  }

  @override
  String get chatOutputViewAll => '전체 보기';

  @override
  String get chatOutputCopyAll => '전문 복사';

  @override
  String get chatOutputCopied => '전문을 복사했어요';

  @override
  String get chatOutputToEnd => '맨 끝으로';

  @override
  String get chatOutputToStart => '맨 위로';

  @override
  String get chatErrApiKey => 'API 키가 올바르지 않거나 만료되었어요';

  @override
  String get chatErrForbidden => '자격 증명을 사용할 수 없거나 권한이 부족해요';

  @override
  String get chatErrBalance => '잔액이 부족해요';

  @override
  String get chatErrAccountQuota => '계정 할당량을 모두 사용했어요';

  @override
  String get chatErrRateLimit => '요청이 너무 잦아요. 잠시 후 다시 시도해 주세요';

  @override
  String get chatErrContextLength => '채팅이 너무 길어요. /compact도 실패하면 새 채팅을 시작하거나 모델을 바꿔 주세요';

  @override
  String get chatErrModelUnavailable => '모델 서비스를 일시적으로 사용할 수 없어요';

  @override
  String get chatErrModelTimeout => '모델 응답 시간이 초과되었어요';

  @override
  String get chatErrModelConnection => '모델 서비스에 연결할 수 없어요';

  @override
  String get chatErrModelEmpty => '모델이 아무 내용도 반환하지 않았어요';

  @override
  String get chatErrEngineOutdated => '이 모델을 사용하려면 최신 엔진이 필요해요';

  @override
  String get chatErrModelUnsupported => '현재 이 모델은 사용할 수 없어요';

  @override
  String get chatSwitchModel => '모델 전환';

  @override
  String get chatErrTurn => '이번 턴에서 오류가 발생했어요';

  @override
  String chatTurnSteps(int count) {
    return '$count단계';
  }

  @override
  String chatTurnFootnoteSemantics(String summary) {
    return '이번 턴 $summary, 턴 기록 보기';
  }

  @override
  String chatTurnToolCalls(int count) {
    return '도구 호출 $count회';
  }

  @override
  String chatTurnMessages(int count) {
    return '메시지 $count개';
  }

  @override
  String chatTurnThoughts(int count) {
    return '추론 $count개';
  }

  @override
  String get chatMe => '나';

  @override
  String chatGoalSemantics(String objective) {
    return '목표, $objective';
  }

  @override
  String chatGoalStateSemantics(String objective, String state) {
    return '목표, $objective, $state';
  }

  @override
  String chatTodoItemSemantics(String content, String state) {
    return '$content, $state';
  }

  @override
  String chatMentionSemantics(String kind, String label) {
    return '$kind: $label';
  }

  @override
  String chatArtifactSemantics(String name, String description) {
    return '$name, $description';
  }

  @override
  String get chatTimeline => '타임라인';

  @override
  String chatTimelineSemantics(String title, String percent) {
    return '타임라인: $title, $percent 완료';
  }

  @override
  String get chatTimelineTasks => '작업';

  @override
  String get chatTimelineReports => '보고서';

  @override
  String get chatTimelineEmpty => '아직 작업 트리가 없어요';

  @override
  String chatTimelineBlockedBy(String reason) {
    return '차단 사유: $reason';
  }

  @override
  String get chatTimelineUncertain => '아직 불확실한 항목';

  @override
  String get chatTimelineForYou => '확인이 필요한 항목';

  @override
  String get chatTimelineDone => '완료됨';

  @override
  String get chatTimelineActive => '진행 중';

  @override
  String get chatTimelinePending => '시작 전';

  @override
  String get chatTimelineBlocked => '차단됨';

  @override
  String chatTimelineReportMinutes(int minutes) {
    return '$minutes분';
  }

  @override
  String chatTimelineReportHours(int hours) {
    return '$hours시간';
  }

  @override
  String get chatTimelineNow => '진행 중';

  @override
  String chatTimelineUpdated(String when) {
    return '$when 업데이트됨';
  }

  @override
  String chatTimelineShare(String percent) {
    return '상위 그룹의 $percent';
  }

  @override
  String chatTimelineTaskCount(int count) {
    return '작업 $count개';
  }

  @override
  String get chatTimelineAsk => '확인 필요';

  @override
  String get chatTimelinePaused => '일시 중지됨';

  @override
  String get chatTimelinePause => '일시 중지';

  @override
  String get chatTimelineResume => '재개';

  @override
  String get chatTimelinePausePlan => '전체 계획 일시 중지';

  @override
  String get chatTimelineResumePlan => '전체 계획 재개';

  @override
  String get chatTimelinePauseHint => 'DSH가 안전한 지점에서 멈추며 지금까지의 진행 상황을 보존해요';

  @override
  String get chatTimelineResumeHint => 'DSH가 멈춘 지점부터 작업을 이어가요';

  @override
  String get chatTimelineDiscuss => '메모';

  @override
  String get chatTimelineDiscussHint => '타임라인에 메모가 저장되며 DSH가 안전한 지점에서 읽고 답변해요';

  @override
  String get chatTimelinePriority => '우선순위';

  @override
  String get chatTimelinePriorityNone => '없음';

  @override
  String get chatTimelineActions => '더 많은 작업';

  @override
  String chatTimelineAbout(String title) {
    return '\'$title\' 관련';
  }

  @override
  String get chatTimelineNoteHint => 'DSH에게 전달할 내용을 적어 주세요…';

  @override
  String get chatTimelineNoteSend => '보내기';

  @override
  String get chatTimelineYou => '나';

  @override
  String get chatTimelineAsked => 'DSH에 전달했어요. 안전한 지점에서 처리할 거예요';

  @override
  String get chatTimelineNoted => 'DSH에 메모를 보냈어요';

  @override
  String get chatTimelineSavedOnly => '타임라인에 저장했지만 DSH에 알리지 못했어요. 나중에 다시 전달할 수 있어요';

  @override
  String get chatTimelineUnavailable => '이 호스트에서는 휴대폰으로 타임라인을 수정할 수 없어요';

  @override
  String get chatTimelineEditFailed => '적용하지 못했어요. 다시 시도해 주세요';

  @override
  String get chatTimelineReceiptWaiting => 'DSH 처리 대기 중';

  @override
  String get chatTimelineReceiptSending => '전송 중';

  @override
  String get chatTimelineReceiptUnknown => '전달되지 않았을 수 있어요';

  @override
  String get chatTimelineOutcomeApplied => '처리됨';

  @override
  String get chatTimelineOutcomeCompleted => '완료됨';

  @override
  String get chatTimelineOutcomeAnswered => '답변 완료';

  @override
  String get chatTimelineOutcomeUnavailable => '처리할 수 없음';

  @override
  String get chatTimelineOutcomeSuperseded => '새 요청으로 대체됨';

  @override
  String get chatTimelineMsgControls => '작업 제어';

  @override
  String get chatTimelineMsgNotes => '토론';

  @override
  String get chatTimelineMsgTask => '작업';

  @override
  String get chatTimelineMsgPlan => '계획';

  @override
  String get chatTimelineMsgLatest => '최근 진행 상황';

  @override
  String get chatTimelineMsgDetails => '세부 정보';

  @override
  String get chatTimelineMsgReference => '답변 참조';

  @override
  String get chatTimelineMsgPause =>
      '안전한 체크포인트에서 이 범위의 진행 중 및 시작 전 작업을 일시 중지하고 사유를 기록해 주세요. 저장된 진행 상황과 기존 차단 상태는 유지해 주세요. 사용자가 요청한 다른 작업이 있으면 계속 진행하고, 없으면 이번 턴을 종료해 주세요.';

  @override
  String get chatTimelineMsgResume =>
      '진행 상황을 유지하면서 선택한 범위의 작업을 계속해 주세요. 먼저 차단된 선행 의존성을 확인하고 실행 가능한 리프 작업을 진행 중으로 전환해 주세요.';

  @override
  String get chatTimelineMsgControlReply => '작업 상태 변경 사항을 기록한 뒤 답변 참조를 사용해 timeline_reply로 결과나 장애 요인을 알려 주세요.';

  @override
  String get chatTimelineMsgNoteRequest =>
      '안전한 체크포인트에서 사용자 메모를 처리하고 답변 참조를 사용해 timeline_reply로 결과를 저장한 뒤 현재 작업을 이어가 주세요.';

  @override
  String get chatTimelineMsgUserNote => '사용자 메모';

  @override
  String get chatTimelineChronicle => '연대기';

  @override
  String get chatTimelineChronicleAll => '전체';

  @override
  String get chatTimelineChronicleReports => '정기 보고서';

  @override
  String get chatTimelineChronicleMilestones => '작업 변경';

  @override
  String get chatTimelineChronicleDiscussions => '토론';

  @override
  String get chatTimelineChronicleEmpty => '아직 기록이 없어요';

  @override
  String chatTimelineCalls(int count) {
    return '$count회 호출';
  }

  @override
  String chatTimelineMoved(int count) {
    return '작업 $count개 진행';
  }

  @override
  String chatTimelineHiatus(String span) {
    return '휴지 $span';
  }

  @override
  String chatTimelineShowMore(int count) {
    return '나머지 $count개 더 보기';
  }

  @override
  String get chatTimelineShowLess => '접기';

  @override
  String get chatTimelineReadMore => '전문 보기';

  @override
  String get chatTimelineChildReports => '하위 요약';

  @override
  String chatTimelineInspectRollup(String levels) {
    return '하위 요약 보기 ($levels)';
  }

  @override
  String get chatTimelineAwaitingReply => 'DSH 답변 대기 중';

  @override
  String get chatTimelineOpenDetails => '세부 정보';

  @override
  String get chatTimelineHistory => '변경 기록';

  @override
  String get chatTimelineRelatedReports => '관련 보고서';

  @override
  String get chatTimelineSubtasks => '하위 작업';

  @override
  String get chatTimelineDescription => '설명';

  @override
  String get chatTimelineDetailsText => '상세 기록';

  @override
  String get chatTimelineLatestNote => '최신 메모';

  @override
  String get chatTimelineUnits => '완료량';

  @override
  String get chatTimelineWeight => '가중치';

  @override
  String get chatTimelineMode => '실행 방식';

  @override
  String get chatTimelineSerial => '순차 실행';

  @override
  String get chatTimelineParallel => '병렬 실행';

  @override
  String get chatTimelineCreated => '생성일';

  @override
  String get chatTimelineLastUpdate => '업데이트';

  @override
  String get chatTimelineActiveWindow => '활동 기간';

  @override
  String get chatTimelineCoverage => '포괄 기간';

  @override
  String get chatTimelineWorked => '작업 시간';

  @override
  String chatTimelineWorkedFor(String span) {
    return '$span 작업함';
  }

  @override
  String get chatTimelineToolCalls => '도구 호출';

  @override
  String get chatTimelineCadence => '주기';

  @override
  String get chatTimelineProgressLines => '진행 상황';

  @override
  String get chatTimelineWindowTasks => '이 기간에 진행한 작업';

  @override
  String chatTimelineAllNotes(int count) {
    return '전체 토론 $count개';
  }

  @override
  String chatTimelineReportError(String error) {
    return '최근 보고서 작성 실패: $error';
  }

  @override
  String get chatTimelineGone => '이 항목은 더 이상 타임라인에 없어요';

  @override
  String chatTimelineRenamed(String title) {
    return '당시 이름: \'$title\'';
  }

  @override
  String get chatTimelineMsgReport => '보고서';

  @override
  String get chatTimelineMsgProgress => '진행 상황';

  @override
  String get chatTimelineMsgUncertain => '미정 사항';

  @override
  String get chatTimelineMsgUserActions => '직접 할 수 있는 일';

  @override
  String chatTimelineSpanDays(int days, int hours) {
    return '$days일 $hours시간';
  }

  @override
  String chatTimelineSpanDaysOnly(int days) {
    return '$days일';
  }

  @override
  String get chatRetrying => '다시 시도 중…';

  @override
  String get chatContinuing => '계속 진행 중…';

  @override
  String get chatHtmlPage => '웹페이지';

  @override
  String chatHtmlFixMessage(String title, String errors) {
    return '웹페이지 \'$title\' 실행 중 오류가 발생했어요:\n$errors\n오류를 수정한 뒤 전체 HTML을 다시 보내 주세요.';
  }

  @override
  String get chatEnhanceAction => '프롬프트 강화';

  @override
  String get chatEnhanceUndoAction => '원래대로 복원';

  @override
  String get chatEnhanceCancelAction => '강화 취소';

  @override
  String get chatEnhanceEmptyInput => '먼저 내용을 입력하세요';

  @override
  String get chatEnhanceInputChanged => '입력 내용이 바뀌어 이번 결과는 적용되지 않았습니다';

  @override
  String get chatEnhanceFilled => '강화 결과를 입력했습니다 · 그대로 편집하거나 보낼 수 있고, ↺를 누르면 원래대로 돌아갑니다';

  @override
  String get chatEnhanceFilledWithContext => '대화 맥락을 반영해 강화했습니다 · ↺를 누르면 원래대로 돌아갑니다';

  @override
  String chatEnhanceTrimmedSuffix(int limit) {
    return '($limit자 제한에 맞춰 간결하게 다듬음)';
  }

  @override
  String get chatEnhanceUndone => '최적화 전 내용으로 되돌렸습니다';

  @override
  String get chatEnhanceUnavailable => '현재 호스트는 아직 프롬프트 강화를 지원하지 않습니다';

  @override
  String get chatEnhanceNoModel => '사용할 수 있는 모델이 없습니다';

  @override
  String get chatEnhanceBusy => '이전 작업이 아직 진행 중입니다. 잠시만 기다려 주세요';

  @override
  String get chatEnhanceTimeout => '강화 시간이 초과되었습니다. 다시 시도하세요';

  @override
  String get chatEnhanceIncomplete => '결과가 불완전하여(모델 출력이 잘림) 입력란에 반영하지 않았습니다';

  @override
  String chatEnhanceFailed(String reason) {
    return '강화 실패: $reason. 초안은 그대로 유지됩니다';
  }

  @override
  String get chatEnhanceNotConnected => '아직 엔진에 연결되지 않았습니다. 연결된 후 다시 시도하세요';

  @override
  String get commonCancel => '취소';

  @override
  String get commonRetry => '다시 시도';

  @override
  String get commonClose => '닫기';

  @override
  String get commonCopied => '복사됨';

  @override
  String get commonSave => '저장';

  @override
  String get commonSettings => '설정';

  @override
  String get commonBack => '뒤로';

  @override
  String get commonCopy => '복사';

  @override
  String get commonDone => '완료';

  @override
  String get commonDelete => '삭제';

  @override
  String get commonInstall => '설치';

  @override
  String get commonShare => '공유';

  @override
  String get commonAdd => '추가';

  @override
  String get commonEdit => '편집';

  @override
  String get commonClear => '지우기';

  @override
  String get commonCollapse => '접기';

  @override
  String get commonEnable => '켜기';

  @override
  String get commonOpen => '열기';

  @override
  String get commonDetails => '세부 정보';

  @override
  String get commonMore => '더보기';

  @override
  String get commonCreate => '만들기';

  @override
  String get commonSend => '보내기';

  @override
  String get commonStop => '중지';

  @override
  String get commonPaste => '붙여넣기';

  @override
  String get commonHide => '숨기기';

  @override
  String get commonLater => '나중에';

  @override
  String get commonConfirm => '확인';

  @override
  String get commonRename => '이름 변경';

  @override
  String get commonContinue => '계속';

  @override
  String get commonNotSet => '설정되지 않음';

  @override
  String get commonDefault => '기본값';

  @override
  String get commonSaved => '저장됨';

  @override
  String get commonSaveFailed => '저장하지 못했어요';

  @override
  String get commonSaveFailedRetry => '저장하지 못했어요. 다시 시도해 주세요';

  @override
  String get commonFailedTryAgain => '완료하지 못했어요. 다시 시도해 주세요';

  @override
  String get commonEngineUnreachable => '엔진에 연결할 수 없어요';

  @override
  String get commonStorageFull => '저장 공간이 부족해요';

  @override
  String get commonConnectionFailed => '연결에 실패했어요';

  @override
  String get commonCopyLink => '링크 복사';

  @override
  String get commonOpenWith => '다른 앱으로 열기';

  @override
  String get commonOpenInWeb => 'DSH Web에서 열기';

  @override
  String get commonUntitledChat => '제목 없는 채팅';

  @override
  String get commonNewChat => '새 채팅';

  @override
  String get commonYesterday => '어제';

  @override
  String get commonSignedIn => '로그인됨';

  @override
  String get commonSignIn => '로그인';

  @override
  String get commonSignOut => '로그아웃';

  @override
  String get commonThisPhone => '이 기기';

  @override
  String get commonRemoteHost => '원격 호스트';

  @override
  String get commonWeb => '웹';

  @override
  String get commonFollowSystem => '시스템 설정';

  @override
  String get commonLight => '라이트';

  @override
  String get commonDark => '다크';

  @override
  String get commonInProgress => '진행 중';

  @override
  String get commonCompleted => '완료됨';

  @override
  String get commonStopped => '중지됨';

  @override
  String get commonCancelled => '취소됨';

  @override
  String get commonRunning => '실행 중';

  @override
  String get commonPaused => '일시 중지됨';

  @override
  String get commonDeclined => '거부됨';

  @override
  String get commonFailed => '실패';

  @override
  String get commonStopping => '중지 중';

  @override
  String get commonWaitingApproval => '승인 대기 중';

  @override
  String get commonWaitingAnswer => '답변 대기 중';

  @override
  String get commonNotConnected => '연결되지 않음';

  @override
  String get commonInstalled => '설치됨';

  @override
  String get commonName => '이름';

  @override
  String get commonStatus => '상태';

  @override
  String get commonVersion => '버전';

  @override
  String get commonOther => '기타';

  @override
  String get commonPin => '고정';

  @override
  String get commonReply => '답장';

  @override
  String get commonUpdate => '업데이트';

  @override
  String get commonViewLogs => '로그 보기';

  @override
  String commonItemCount(int count) {
    return '$count개 항목';
  }

  @override
  String commonMonthDay(String month, int day) {
    return '$month월 $day일';
  }

  @override
  String get companionPhoneConnectionReplaced => '다른 휴대폰 연결이 이 세션을 이어받았어요. 현재 컴패니언 세션으로 돌아가 다시 시도해 주세요.';

  @override
  String get companionPhoneSessionUnavailable => '호스트에서 현재 컴패니언 세션을 찾을 수 없거나 프리셋이 변경되었어요. 컴패니언 하우스를 다시 열어 주세요.';

  @override
  String get companionPhoneToolsConflict => '이번 차례에 휴대폰 도구를 연결하지 못했어요. 현재 컴패니언 세션에 다시 들어와 시도해 주세요.';

  @override
  String get companionHostSelectionChanged => '호스트에서 선택한 모델이 바뀌었어요. 현재 세션을 확인한 뒤 다시 보내 주세요.';

  @override
  String get companionLocalDisconnected => '로컬 엔진에 연결되지 않았어요. 엔진이 실행 중인지 확인해 주세요.';

  @override
  String get companionLocalUnavailable => '로컬 엔진에서 컴패니언 세션을 열 수 없어요. 엔진과 컴패니언 프리셋을 확인해 주세요.';

  @override
  String get companionLocalModelUnavailable => '로컬 엔진에서 이전 모델을 사용할 수 없어요. 모델 설정을 확인해 주세요.';

  @override
  String get companionContinuedOnPhone => '호스트가 방금 메시지를 받지 못해, 이번 차례는 라이트 모드로 이어서 진행했어요.';

  @override
  String get companionLogOnDevice => '기기 내 기록';

  @override
  String companionSessionUsingTool(String tool) {
    return '$tool 사용 중';
  }

  @override
  String get companionTitle => '컴패니언 하우스';

  @override
  String get companionEntrySubtitle => '잠시 함께 지내 보세요';

  @override
  String get companionDefaultName => '그녀';

  @override
  String companionInputHint(String name) {
    return '$name에게 말을 걸어 보세요';
  }

  @override
  String get companionMenu => '더 보기';

  @override
  String get companionVoice => '음성';

  @override
  String get companionSystemAssistant => '시스템 디지털 어시스턴트';

  @override
  String get companionAssistantChoose => '기본 디지털 어시스턴트 선택';

  @override
  String get companionAssistantChooseHint => '시스템 설정에서 \'DSH Go 컴패니언\'을 기본 어시스턴트로 지정하면 제스처나 버튼으로 언제든 부를 수 있어요.';

  @override
  String get companionAssistantSelected => '이미 기본 어시스턴트로 설정되어 있어요. 여기를 눌러 언제든 다른 앱으로 바꿀 수 있어요.';

  @override
  String get companionAssistantSettingsMissing => '어시스턴트 선택 화면을 열 수 없어요. 시스템 설정에서 \'기본 디지털 어시스턴트\'를 검색해 변경해 주세요.';

  @override
  String get companionAssistantSharePage => '호출 시 화면 텍스트 함께 보내기';

  @override
  String get companionAssistantSharePageHint => '시스템이 읽기를 허용한 화면 텍스트만 모델에 함께 보내요. 전송 전에 언제든 삭제할 수 있어요.';

  @override
  String get companionAssistantPageAttached => '현재 화면 텍스트 첨부됨';

  @override
  String get companionAssistantCalendarAccess => '캘린더 읽기 허용';

  @override
  String get companionAssistantCalendarHint => '그녀와 휴대폰 도구가 표시된 일정을 읽을 수 있도록 허용해요. 조회 결과는 현재 모델로 전송돼요.';

  @override
  String get companionAssistantCalendarAllowed => '일정 읽기가 허용되어 있어요. 여기를 눌러 시스템 권한에서 언제든 철회할 수 있어요.';

  @override
  String get companionAssistantAppPermissions => '시스템 앱 권한 열기';

  @override
  String get companionStop => '멈추기';

  @override
  String get companionSend => '전송';

  @override
  String get companionNotConnected => '지금은 엔진에 연결할 수 없어요. 잠시 뒤에 다시 말해 줄래요?';

  @override
  String get companionSendFailed => '방금 말이 전달되지 않았어요. 한 번 더 말해 줄래요?';

  @override
  String get companionAgentRetryClosed =>
      '방금 그 일은 제가 이미 시작했을 수도 있어서 두 번 하게 될까 봐 걱정돼요. 먼저 \'부탁한 일\'에서 확인해 본 뒤 계속할지 알려 주실래요?';

  @override
  String get companionPhoneRunStopped => '휴대폰 작업이 중간에 끊겨서 중복 실행될까 봐 잠시 멈춰 두었어요. 지금 휴대폰 화면을 확인해 보시고 계속할지 알려 주세요.';

  @override
  String get companionLogTitle => '채팅 기록';

  @override
  String get companionContextUnsupported =>
      '이 호스트 버전이 너무 오래되어 그녀의 설정과 기억을 전달할 수 없고, 보낸 메시지만 전송돼요. 호스트를 업데이트하거나 라이트 모드로 전환해 주세요.';

  @override
  String get companionLogEmpty => '아직 나눈 대화가 없어요.';

  @override
  String get companionLogYou => '나';

  @override
  String get companionLogOpenChat => '메인 채팅에서 보기';

  @override
  String get companionLogOlder => '이전 기록 불러오기';

  @override
  String companionLogSteps(int count) {
    return '$count단계';
  }

  @override
  String get companionLogFilterAll => '전체';

  @override
  String get companionLogFilterMedia => '이미지 및 파일';

  @override
  String get companionLogFilterScreen => '화면 보며 한 말';

  @override
  String get companionLogSearch => '채팅 기록 검색';

  @override
  String get companionLogNoMatch => '일치하는 기록이 없어요.';

  @override
  String get companionLogScreenTag => '화면 보기';

  @override
  String get companionLogExpand => '채팅 기록 펼치기';

  @override
  String get companionLogCollapse => '하우스로 돌아가기';

  @override
  String get companionLogHalf => '반화면으로 보기';

  @override
  String get companionOrbFrameHint => '드래그해 이동, 두 손가락으로 크기 조절';

  @override
  String get companionOrbFrameReset => '초기화';

  @override
  String get companionOrbFrameDone => '완료';

  @override
  String get companionMenuHistory => '채팅 기록 보기';

  @override
  String get companionMenuRestart => '대화 비우기';

  @override
  String get companionMenuRestartHint => '새 대화 시작';

  @override
  String get companionMenuRestartConfirm => '방금 나눈 대화는 잊고 새로 시작해요. 이전 기록은 호스트에 그대로 남아요.';

  @override
  String get companionMenuRemovePack => '에셋 제거';

  @override
  String get companionMenuRemoveConfirm => '이 휴대폰의 캐릭터 에셋만 삭제하며 채팅 기록은 그대로 유지돼요. 언제든 다시 가져올 수 있어요.';

  @override
  String companionCreditAuthor(String name) {
    return '제작: $name';
  }

  @override
  String get companionSetupTitle => '집으로 데려오기';

  @override
  String get companionSetupBody => '캐릭터 에셋은 앱 설치 용량을 차지하지 않아요. 에셋 팩(zip)을 가져오면 바로 만날 수 있어요.';

  @override
  String get companionSetupImport => '에셋 팩 가져오기';

  @override
  String get companionFailedTitle => '불러오지 못했어요';

  @override
  String companionFailedBody(String reason) {
    return '캐릭터를 불러오지 못했어요 ($reason). 에셋 팩을 다시 가져와 보세요.';
  }

  @override
  String get companionFailedBodyPlain => '방금 캐릭터를 불러오지 못했어요. 먼저 다시 시도해 보고, 그래도 안 되면 에셋 팩을 다시 가져와 주세요.';

  @override
  String get companionPackBroken => '파일을 열 수 없어요. 손상되었거나 올바른 에셋 팩이 아닐 수 있어요.';

  @override
  String get companionPackRuntimeMismatch => '에셋 팩의 런타임이 현재 앱 버전과 호환되지 않아요.';

  @override
  String get companionPackNoRuntime => '캐릭터만 들어 있는 팩이에요. 아직 런타임이 설치되지 않았으니 먼저 전체 에셋 팩을 가져와 주세요.';

  @override
  String get companionPackNoModel => '팩 안에서 Live2D 모델(.model3.json)을 찾을 수 없어요. 모델 폴더 전체를 zip으로 압축해 다시 가져와 주세요.';

  @override
  String get companionPackUnsafe => '안전하지 않은 파일이나 경로가 포함되어 가져오기를 취소했어요.';

  @override
  String get companionPackTooLarge => '에셋 팩 용량이 너무 커요.';

  @override
  String get companionPackStorage => '파일을 저장하지 못했어요. 휴대폰 저장 공간이 충분한지 확인해 주세요.';

  @override
  String companionGreetFirst(String name) {
    return '반가워요, 제 이름은 \'$name\'! 앞으로 여기서 함께 지낼게요. 잘 부탁해요.';
  }

  @override
  String get companionGreetMorning => '좋은 아침이에요! 오늘도 아침 꼭 챙겨 드세요.';

  @override
  String get companionGreetNoon => '벌써 점심시간이에요. 식사는 하셨나요?';

  @override
  String get companionGreetAfternoon => '좋은 오후예요. 방금까지 멍하니 있었어요.';

  @override
  String get companionGreetEvening => '좋은 저녁이에요. 오늘 하루는 어땠어요?';

  @override
  String get companionGreetLate => '이렇게 늦은 시간인데 아직 안 주무셨어요?';

  @override
  String get companionGreetLong => '오랜만이에요! 저를 잊으신 줄 알았잖아요.';

  @override
  String get companionGreetBack => '어라? 또 오셨네요.';

  @override
  String get companionGreetEasterEgg => '방금 정보 페이지에서 문을 열 번 두드리는 소리가 들렸는데… 숨겨진 승선권을 찾으셨나요?';

  @override
  String get companionGreetStargazer => '우와, DSH Go에 별을 밝혀 주신 걸 봤어요! 앞에서 빛을 비춰 주시니 깊은 바다가 전혀 어둡지 않아요.';

  @override
  String companionGreetWorkshopLikes(int total) {
    return '기쁜 소식이에요! 워크숍 작품이 벌써 좋아요 $total개를 받았어요. 다들 정말 좋아하네요.';
  }

  @override
  String companionGreetWorkshopLikesWork(String title, int total) {
    return '기쁜 소식이에요! \'$title\' 작품이 벌써 좋아요 $total개를 받았어요. 다들 정말 좋아하네요.';
  }

  @override
  String companionGreetWorkshopDownloads(int total) {
    return '우와, 워크숍 작품이 벌써 $total번이나 설치되었어요! 정말 대단해요!';
  }

  @override
  String companionGreetWorkshopDownloadsWork(String title, int total) {
    return '우와, \'$title\' 작품이 벌써 $total번이나 설치되었어요! 정말 대단해요!';
  }

  @override
  String get companionWake => '음… 잔 게 아니라 잠깐 눈만 감고 있었어요.';

  @override
  String get companionPat1 => '헤헤… 조금만 더 쓰다듬어 줘도 돼요.';

  @override
  String get companionPat2 => '으응, 기분 좋아요.';

  @override
  String get companionPat3 => '머리가 다 헝클어지잖아요.';

  @override
  String get companionTapHead1 => '왜 그러세요?';

  @override
  String get companionTapHead2 => '음?';

  @override
  String get companionTapFace1 => '볼은 찌르지 마세요.';

  @override
  String get companionTapFace2 => '앗, 손이 차가워요.';

  @override
  String get companionTapFace3 => '제 얼굴에 뭐 묻었나요?';

  @override
  String get companionTapBody1 => '앗, 깜짝 놀랐잖아요.';

  @override
  String get companionTapBody2 => '무슨 일이에요?';

  @override
  String get companionTapBody3 => '앞치마 방금 빨았는데!';

  @override
  String get companionTapTail1 => '꼬리는 함부로 만지면 안 돼요!';

  @override
  String get companionTapTail2 => '으악, 간지러워요.';

  @override
  String get companionTapTail3 => '이건 정말 소중한 꼬리거든요.';

  @override
  String get companionTapLegs1 => '바닥에 뭐라도 떨어졌나요?';

  @override
  String get companionTapLegs2 => '어디를 보시는 거예요?';

  @override
  String get companionTease1 => '그만 장난치세요, 어지러워요.';

  @override
  String get companionTease2 => '한 번만 더 찌르면 이제 안 놀아 줄 거예요!';

  @override
  String get companionTease3 => '혹시 지금 많이 심심하신가요?';

  @override
  String get companionShake1 => '우와, 흔들지 마세요!';

  @override
  String get companionShake2 => '어지러워요… 물이 막 출렁거려요.';

  @override
  String get companionShake3 => '계속 흔들면 거품을 뿜어 버릴 거예요!';

  @override
  String get companionShakeDizzy => '어지러워요… 세상이 빙글빙글 돌아요.';

  @override
  String get companionStatusIdle => '멍때리는 중';

  @override
  String get companionStatusListening => '듣는 중';

  @override
  String get companionStatusThinking => '생각하는 중';

  @override
  String get companionStatusSpeaking => '말하는 중';

  @override
  String get companionStatusSleeping => '자는 중';

  @override
  String get companionStatusAway => '자리 비움';

  @override
  String get companionListening => '듣고 있어요…';

  @override
  String get companionTouchHint => '머리를 살짝 쓰다듬어 보세요';

  @override
  String get companionArriving => '헤엄쳐 오고 있어요…';

  @override
  String get companionPrivacyLine => '에셋은 이 휴대폰에만 저장되며 채팅은 현재 호스트를 통해 진행돼요.';

  @override
  String get companionMemoryTitle => '그녀가 기억하는 것';

  @override
  String get companionMemoryCard => '카드';

  @override
  String get companionMemoryPerson => '인물 프로필';

  @override
  String get companionMemoryDiary => '일기';

  @override
  String get companionMemoryImpression => '당신에 대한 인상';

  @override
  String get companionMemorySearchTitle => '기억 검색';

  @override
  String get companionMemorySearchDescription => '약 24 MB의 로컬 모델을 다운로드해 휴대폰에서 바로 관련된 기억을 검색해요.';

  @override
  String get companionMemorySearchDownload => '모델 다운로드';

  @override
  String get companionMemorySearchReady => '로컬 모델 준비 완료';

  @override
  String get companionMemorySearchDownloading => '다운로드 중…';

  @override
  String get companionMemorySearchFailed => '로컬 모델을 준비하지 못했어요. 다시 다운로드해 보세요.';

  @override
  String get companionMemorySearchUnavailable => '이 기기에서는 로컬 기억 검색을 지원하지 않아요.';

  @override
  String companionMemoryScope(String host) {
    return '$host에 저장되며 두 모드에서 함께 사용해요. 언제든 수정하거나 잊게 할 수 있어요.';
  }

  @override
  String get companionMemoryAdd => '추가';

  @override
  String get companionMemoryEdit => '현재 내용 업데이트';

  @override
  String get companionMemorySave => '저장';

  @override
  String get companionMemoryHint => '예: 무가당 차를 좋아하고 커피는 마시지 않아요';

  @override
  String get companionMemoryForget => '잊기';

  @override
  String get companionMemoryForgetTitle => '이 기억을 잊게 할까요?';

  @override
  String get companionMemoryEmpty => '아직 기억해 둔 내용이 없어요';

  @override
  String get companionMemoryEmptyHint => '대화를 나누면서 천천히 기억해 가요. 꼭 기억해 주었으면 하는 내용은 여기에 직접 적어 둘 수 있어요.';

  @override
  String get companionMemoryUnsupported => '이 호스트는 아직 그녀의 기억을 저장할 수 없어요';

  @override
  String get companionMemoryUnsupportedHint => 'DSH Remote 중계에서는 지원되지 않거나, 이 호스트의 dsh-go 브리지가 오래되었어요.';

  @override
  String get companionMemoryLoadFailed => '불러오지 못했어요';

  @override
  String get companionMemoryRetry => '다시 시도';

  @override
  String get companionMemoryConflict => '방금 다른 곳에서 변경되어 새로고침했어요';

  @override
  String get companionMemoryFull => '기억이 가득 찼어요. 먼저 몇 가지를 지워 주세요';

  @override
  String get companionMemorySaveFailed => '저장하지 못했어요. 다시 시도해 볼까요?';

  @override
  String get companionStatusSnacking => '간식 먹는 중';

  @override
  String get companionStatusPlaying => '거품 놀이 중';

  @override
  String get companionStatusResting => '쿠션에서 쉬는 중';

  @override
  String get companionSnack1 => '냠냠— 맛있어요!';

  @override
  String get companionSnack2 => '김 맛이에요, 고마워요.';

  @override
  String get companionSnack3 => '음… 하나만 더 먹어도 될까요?';

  @override
  String get companionPlay1 => '헤이, 잡았어요!';

  @override
  String get companionPlay2 => '거품이 말랑말랑해서 재밌어요.';

  @override
  String get companionPlay3 => '또 둥실둥실 돌아왔네요.';

  @override
  String get companionRest1 => '그럼 여기 잠깐 기대어 쉴게요.';

  @override
  String get companionRest2 => '말씀하세요, 듣고 있어요.';

  @override
  String get companionTouchHintHome => '조개, 거품, 쿠션을 눌러 보거나 간식을 입 쪽으로 끌어다 주세요';

  @override
  String get companionMenuMode => '대화 방식';

  @override
  String get companionModeLight => '라이트';

  @override
  String get companionModeLightHint => '채팅 전용. 엔진 없이 휴대폰에서 모델에 직접 연결해요';

  @override
  String get companionModeFull => '전체';

  @override
  String get companionModeFullHint => '도구와 휴대폰 제어를 포함한 호스트의 DSH 엔진';

  @override
  String get companionModelTitle => '그녀의 모델';

  @override
  String get companionModelFullHint => '화면 코멘트와 기억 정리에도 이 모델을 사용해요';

  @override
  String get companionModelFlash => 'DeepSeek Flash';

  @override
  String get companionModelFlashHint => '빠르고 경제적이에요';

  @override
  String get companionModelPro => 'DeepSeek V4 Pro';

  @override
  String get companionModelProHint => '더 똑똑하지만 조금 느리고 비용이 높아요';

  @override
  String get companionMindOther => '다른 모델';

  @override
  String get companionMindOtherHint => '주소와 API 키를 입력해 원하는 서비스를 연결해요';

  @override
  String get companionMindImages => '이미지 인식';

  @override
  String get companionMindImagesHint => '켜면 앨범 속 사진을 함께 볼 수 있어요';

  @override
  String get companionMindWorks => '연결되었어요. 사용할 수 있어요.';

  @override
  String companionMindFailed(String detail) {
    return '테스트 실패: $detail';
  }

  @override
  String get companionMindUse => '이 모델 사용';

  @override
  String get companionLightNoKey =>
      '아직 사용할 수 있는 모델이 없어요. 설정에서 DeepSeek API 키를 입력하거나 \'그녀의 모델\'에서 다른 모델을 고르면 대화할 수 있어요.';

  @override
  String get companionLightBadKey => 'API 키가 잘못되었거나 만료된 것 같아요.';

  @override
  String get companionLightNoModel => '해당 서비스에서 이 모델을 찾을 수 없어요. 모델 이름과 주소를 확인해 주세요.';

  @override
  String get companionLightNoCredit => '계정 잔액이 부족해요. 충전한 뒤에 다시 찾아와 주세요.';

  @override
  String get companionLightUnreachable => '모델 서비스에 연결할 수 없어요. 네트워크와 주소를 확인해 주세요.';

  @override
  String get companionLightBusy => '지금 서비스가 조금 바쁜 것 같아요. 잠시 뒤에 다시 말해 줄래요?';

  @override
  String get companionNotConnectedTryLight => '지금은 컴퓨터에 연결할 수 없어요. 연결 상태를 확인하거나 \'대화 방식\'에서 라이트 모드로 바꿔 보세요.';

  @override
  String get companionHostModelUnavailable => '컴퓨터에서 아직 모델을 선택하지 않았어요. 모델을 선택한 뒤 대화하거나 \'대화 방식\'에서 라이트 모드로 바꿔 보세요.';

  @override
  String get companionHostUnavailable => '지금은 컴퓨터를 통해 이 대화를 시작할 수 없어요. 연결과 업데이트를 확인하거나 \'대화 방식\'에서 라이트 모드로 바꿔 보세요.';

  @override
  String get companionMenuRestartLightHint => '이전 기록을 남기고 새 대화 시작';

  @override
  String get companionMenuRestartLightConfirm => '새 대화를 시작할까요? 그녀가 기억하는 내용과 이전 채팅 기록은 그대로 유지돼요.';

  @override
  String get companionInviteRest => '저랑 같이 쿠션에서 잠깐 쉴래요?';

  @override
  String get companionInviteAccept => '좋아요';

  @override
  String get companionInviteDecline => '나중에요';

  @override
  String get companionInviteYes1 => '헤헤, 아주 잠깐만 쉬어요.';

  @override
  String get companionInviteYes2 => '먼저 편하게 누울게요. 당신도 긴장 푸세요.';

  @override
  String get companionMenuPace => '먼저 말을 거는 빈도';

  @override
  String get companionPaceHint => '조용히 함께 있을 때만 가끔 말을 걸어요(휴식 제안이나 다른 대화 이야기). 심야에는 방해하지 않고, 방문당 최대 한 번만 제안해요.';

  @override
  String get companionPaceQuiet => '조용함';

  @override
  String get companionPaceQuietHint => '먼저 말을 걸지 않고, 말을 걸었을 때만 대답해요';

  @override
  String get companionPaceRare => '가끔';

  @override
  String get companionPaceRareHint => '하루 최대 2회, 최소 6시간 간격';

  @override
  String get companionPaceOften => '자주';

  @override
  String get companionPaceOftenHint => '하루 최대 6회, 최소 2시간 간격';

  @override
  String get companionPaceChatty => '수다스러움';

  @override
  String get companionPaceChattyHint => '하루 최대 12회, 최소 30분 간격';

  @override
  String get companionSetupBundled => '집으로 데려오기';

  @override
  String get companionSetupBodyBundled => '앱 안에 기본으로 담겨 있어 한 번만 누르면 기기에 풀려요. 다른 에셋 팩이나 Live2D 모델 zip도 가져올 수 있어요.';

  @override
  String get companionSetupImportOther => '다른 에셋 팩 가져오기';

  @override
  String get companionMenuRemoveConfirmBundled => '이 기기에 압축 해제된 캐릭터 에셋만 삭제하며 채팅 기록은 그대로 남아요. 언제든 다시 데려올 수 있어요.';

  @override
  String get companionHug1 => '음… 꼬옥 안아 주세요.';

  @override
  String get companionHug2 => '이렇게 안겨 있으니까 참 포근해요.';

  @override
  String get companionHug3 => '조금만 더 안아 주세요, 딱 조금만요.';

  @override
  String get companionBondTitle => '우리의 사이';

  @override
  String get companionBond0 => '첫 만남';

  @override
  String get companionBond1 => '익숙해짐';

  @override
  String get companionBond2 => '친구';

  @override
  String get companionBond3 => '가까워짐';

  @override
  String get companionBond4 => '아주 친밀함';

  @override
  String get companionBond5 => '떼려야 뗄 수 없음';

  @override
  String get companionCloser1 => '이제는… 전만큼 긴장되지 않는 것 같아요.';

  @override
  String get companionCloser2 => '함께 있을수록 점점 더 편안해져요.';

  @override
  String get companionCloser3 => '앞으로도 자주 놀러 와 주세요. 보고 싶을 거예요.';

  @override
  String get companionCloser4 => '당신이 곁에 있으면 가만히 있어도 기분이 좋아요.';

  @override
  String get companionCloser5 => '어느새 당신이 함께하는 게 제 하루의 자연스러운 일부가 되었어요.';

  @override
  String get companionPatClose => '머리 쓰다듬어 주는 게 제일 좋아요.';

  @override
  String get companionHugClose => '조금 더 꽉 안아 주셔도 괜찮아요.';

  @override
  String get companionTaskDoneUntitled => '맡겨 두신 작업이 끝났어요.';

  @override
  String get companionTaskFailedUntitled => '맡겨 두신 작업에서 오류가 난 것 같아요. 확인해 볼까요?';

  @override
  String get companionTaskOpen => '확인하기';

  @override
  String get companionMenuSignals => '먼저 꺼낼 이야기';

  @override
  String get companionAlwaysOn => '항상 곁에 있기';

  @override
  String get companionAlwaysOnHint => '하우스를 나가도 알림창에서 함께하며, 그 자리에서 바로 답장할 수 있어요.';

  @override
  String get companionAlwaysOnRunning => '알림창에서 함께하고 있어요';

  @override
  String get companionAlwaysOnNoNotify => '알림이 꺼져 있어요. 알림을 켜야 알림창에서 답장할 수 있어요';

  @override
  String get companionAlwaysOnFailed => '이번에는 알림창에 머무르지 못했어요. 다시 켜 보세요';

  @override
  String get companionSignalsHint =>
      '이 작은 혼잣말들은 하우스 안에서만 보이며 모델로 전송되지 않아요. 빈도는 \'먼저 말을 거는 빈도\'와 할당량을 공유하며, 심야나 \'조용함\' 모드에서는 말하지 않아요.';

  @override
  String get companionSignalState => '다른 대화 살펴보기';

  @override
  String get companionSignalStateHint => '이 호스트의 다른 대화가 끝나거나 실패하면 눈치채요';

  @override
  String get companionSignalSpeech => '짧게 귀띔하기';

  @override
  String get companionSignalSpeechHint => '조용히 있을 때 한마디 건네요';

  @override
  String get companionSignalVoice => '소리로 읽어 주기';

  @override
  String get companionSignalVoiceHint => '음성이 켜져 있을 때 이 말을 소리로 읽어 줘요';

  @override
  String get companionSignalNight => '심야 휴식 알림';

  @override
  String get companionSignalNightHint => '늦은 밤 하우스에 오래 머물면 다정하게 한 번 쉬자고 말해요';

  @override
  String get companionSignalLateUse => '이렇게 늦었는데 아직 함께 계시네요… 이제 조금 쉬는 게 어떨까요?';

  @override
  String get companionRecallTitle => '전체 모드에서 기억 자동 떠올리기';

  @override
  String get companionRecallHint => '켜면 새 대화가 시작되며, 기억 내용을 바꾸면 자동으로 꺼져요';

  @override
  String get companionRecallConfirm =>
      '켜면 전체 모드에서 답장할 때마다 확인된 기억(최대 12개)을 함께 보내고 새 대화를 시작해요(기존 대화는 목록에 남아요). 기억을 수정하면 자동으로 꺼지며 필요할 때 다시 켤 수 있어요.';

  @override
  String get companionRecallTurnOn => '켜기';

  @override
  String get companionRecallOn => '좋아요, 이번 새 대화부터 기억해 달라고 하신 일들을 잘 떠올릴게요.';

  @override
  String get companionRecallBusy => '다른 대화에서 기억 자동 떠올리기를 사용 중이에요. 먼저 그쪽에서 꺼 주세요.';

  @override
  String get companionRecallUnsupported => '이 호스트에서는 지금 기억 자동 떠올리기를 켤 수 없어요';

  @override
  String get companionRecallFailed => '기억 자동 떠올리기를 켜지 못했어요. 다시 시도해 주세요';

  @override
  String get companionRecallOff => '기억 자동 떠올리기가 꺼졌어요. 다음 메시지부터 새 대화가 시작돼요';

  @override
  String get companionRecallOffFailed => '기억 자동 떠올리기를 끄지 못했어요. 다시 시도해 주세요';

  @override
  String get companionRecallStopped => '기억이 변경되어 자동 떠올리기가 일시 중지되고 새 대화로 바뀌었어요. 필요하면 메뉴에서 다시 켜 주세요.';

  @override
  String get companionMenuVoice => '그녀의 목소리';

  @override
  String get companionMenuVoiceHint => '휴대폰 기본 음성으로 그녀의 말을 읽어 줘요';

  @override
  String get companionVoiceHello => '안녕하세요, 제 목소리예요. 마음에 드시면 그대로 켜 두세요.';

  @override
  String get companionVoiceUnavailable => '휴대폰에 중국어 음성이 설치되어 있지 않아요. 시스템 설정 › \'텍스트 음성 변환\'에서 설치하면 켤 수 있어요.';

  @override
  String get companionWidgetWaiting => '하우스에서 기다리고 있어요';

  @override
  String get companionVoiceOn => '목소리 켜기';

  @override
  String get companionVoiceOffHint => '켜면 선택한 목소리로 먼저 인사를 건네요.';

  @override
  String get companionVoiceOff => '꺼짐';

  @override
  String get companionVoiceSource => '음성 소스';

  @override
  String get companionVoiceSystem => '휴대폰 기본 음성';

  @override
  String get companionVoiceSystemHint => '시스템 텍스트 음성 변환으로 오프라인에서도 쓸 수 있어요';

  @override
  String get companionVoiceOpenai => 'OpenAI 호환 API';

  @override
  String get companionVoiceOpenaiHint => 'OpenAI, SiliconFlow 및 자체 호스팅 서비스(GPT-SoVITS, CosyVoice, edge-tts) 지원';

  @override
  String get companionVoiceCustom => '사용자 지정 HTTP';

  @override
  String get companionVoiceCustomHint => '기타 API: 요청과 응답 형식을 직접 입력해요';

  @override
  String get companionVoiceApi => 'API';

  @override
  String get companionVoiceBase => '주소';

  @override
  String get companionVoiceBaseHelper => '/v1까지만 입력하세요. 앱이 /audio/speech를 자동으로 붙여요';

  @override
  String get companionVoiceKeyHelper => '이 휴대폰의 보안 저장소에 보관돼요';

  @override
  String get companionVoiceModel => '모델';

  @override
  String get companionVoiceVoice => '음색';

  @override
  String get companionVoiceVoiceHelper => '서비스에서 제공하는 음색 이름(예: alloy)이나 자체 서버의 화자 이름';

  @override
  String get companionVoiceRequest => '요청';

  @override
  String get companionVoiceUrl => '요청 URL';

  @override
  String get companionVoiceUrlHelper => 'URL 안에서도 {text} 변수를 사용할 수 있어요';

  @override
  String get companionVoiceMethod => '메서드';

  @override
  String get companionVoiceHeaders => '요청 헤더';

  @override
  String get companionVoiceHeadersHelper => '한 줄에 하나씩 입력하며 보안 저장소에 보관돼요';

  @override
  String get companionVoiceBody => '요청 본문';

  @override
  String get companionVoiceBodyHelper => '{text} 부분은 그녀가 말할 내용으로 바뀌어요';

  @override
  String get companionVoiceField => '오디오 필드';

  @override
  String get companionVoiceFieldHelper =>
      'JSON 응답일 때 오디오 필드 경로 입력(예: data.audio, base64 또는 URL). 오디오 스트림을 직접 반환하면 비워 두세요';

  @override
  String get companionVoicePrivacy => '그녀가 말할 텍스트가 입력하신 서비스로 전송돼요.';

  @override
  String get companionVoicePreview => '미리 듣기';

  @override
  String get companionVoicePreviewing => '요청 중…';

  @override
  String get companionVoicePreviewOk => '잘 작동해요. 목소리가 들리셨나요?';

  @override
  String companionVoicePreviewFailed(String reason) {
    return '실패: $reason';
  }

  @override
  String get companionVoiceNotSetUp => '먼저 위의 주소를 입력해 주세요.';

  @override
  String get companionVoiceFallback => '외부 음성 서비스에 연결하지 못해 휴대폰 기본 음성으로 대신 읽었어요';

  @override
  String get companionGreetFirstNameless => '반가워요, 앞으로 여기서 지낼게요. 잘 부탁해요.';

  @override
  String companionRenamed(String name) {
    return '\'$name\'… 좋아요, 앞으로 이 이름으로 불릴게요.';
  }

  @override
  String get companionVoicePreset => '인기 서비스';

  @override
  String get companionVoicePresetHint => '샤오미 MiMo, OpenAI, SiliconFlow, Alibaba Model Studio: API 키만 입력하면 바로 쓸 수 있어요';

  @override
  String get companionVoiceService => '서비스';

  @override
  String companionVoiceKeyWhere(String site) {
    return '$site에서 발급받으세요. 이 휴대폰의 보안 저장소에 보관돼요';
  }

  @override
  String get companionVoiceVoiceCustomHelper => '목록에서 고르거나 서비스에서 제공하는 음색 ID를 직접 입력하세요';

  @override
  String get companionVoiceStyle => '말투 스타일';

  @override
  String get companionVoiceStyleHelper => '말하는 분위기를 적으면 그에 맞춰 읽어 줘요. 비워 두면 기본 부드러운 소녀 음색으로 읽어요';

  @override
  String get companionVoiceFemale => '여성';

  @override
  String get companionVoiceMale => '남성';

  @override
  String get companionClonePreset => '프리셋 음색';

  @override
  String get companionCloneMine => '목소리 복제';

  @override
  String get companionVoicePresetVoice => '프리셋 음색';

  @override
  String get companionCloneRecording => '녹음 파일';

  @override
  String get companionCloneHelper => '본인 또는 동의를 받은 5–30초 분량의 깨끗한 단독 음성(mp3/wav, ≤7 MB)을 선택하세요. 말할 때마다 이 샘플이 샤오미로 전송돼요.';

  @override
  String get companionCloneNone => '아직 녹음 파일이 없어요';

  @override
  String companionCloneReady(String detail) {
    return '업로드됨 · $detail';
  }

  @override
  String companionCloneSeconds(int n) {
    return '$n초';
  }

  @override
  String get companionClonePick => '녹음 파일 선택';

  @override
  String get companionCloneReplace => '파일 바꾸기';

  @override
  String get companionCloneTooLarge => '녹음 파일이 너무 커요(최대 7 MB). 조금 짧게 잘라서 다시 시도해 주세요.';

  @override
  String get companionCloneNotAudio => 'mp3 또는 wav 형식의 녹음 파일만 지원해요.';

  @override
  String get companionCloneFailed => '이 녹음 파일을 읽지 못했어요.';

  @override
  String get companionMenuPersona => '그녀의 설정';

  @override
  String get companionPersonaName => '이름';

  @override
  String get companionPersonaNameHelper => '비워 두면 에셋 팩의 기본 이름을 사용해요';

  @override
  String get companionPersonaCallMe => '나를 부르는 호칭';

  @override
  String get companionPersonaCallMeHint => '예: 지수';

  @override
  String get companionPersonaCallMeHelper => '비워 두면 따로 호칭을 부르지 않아요';

  @override
  String get companionPersonaText => '페르소나';

  @override
  String get companionPersonaTextLabel => '그녀의 정체성과 말투';

  @override
  String get companionPersonaTextHelper => '성격, 배경, 말버릇, 금기 사항을 자유롭게 적어 보세요. 표정과 동작 태그는 앱이 자동으로 붙여 줘요.';

  @override
  String get companionPersonaReset => '기본값 복원';

  @override
  String get companionPersonaFooter => '라이트 모드에서는 다음 답장부터, 전체 모드에서는 다음 메시지를 보낼 때 적용돼요.';

  @override
  String get companionMenuMoves => '동작 및 표정';

  @override
  String get companionMovesHint =>
      '모델 기본 표정과 동작: 켠 항목은 AI가 자유롭게 사용해요(각 최대 24개, 순서대로). 이름을 눌러 이름을 바꾸고 ▶ 버튼으로 미리 볼 수 있어요.';

  @override
  String get companionMovesNone => '이 모델에는 기본 표정이나 동작이 없어 내장 동작을 사용해요.';

  @override
  String get companionMovesRename => '이름 바꾸기';

  @override
  String get companionMovesTry => '미리 보기';

  @override
  String get companionPackLegacyModel =>
      '구버전 Cubism 2 모델(.moc)이에요. 이 휴대폰 런타임은 Cubism 3+의 .moc3만 지원해요. Cubism Editor에서 moc3로 다시 내보낸 뒤 가져와 주세요.';

  @override
  String companionFailedMocVersion(String version, String latest) {
    return '모델 버전이 너무 높아요(moc v$version). 현재 런타임은 최대 v$latest까지 지원해요. Cubism Editor에서 하위 버전으로 내보내 주세요.';
  }

  @override
  String get companionMenuAdapt => '이 모델에 맞추기';

  @override
  String get companionAdaptHint =>
      '사용자 모델(호출당 과금)로 고개 돌리기, 눈 깜빡임, 표정, 터치 영역을 익히게 해요.\n\n모델 이름, 파라미터·동작·파츠 이름, 메모, 현재 매핑 표만 전송하며 모델 파일이나 텍스처는 절대 보내지 않아요.';

  @override
  String get companionAdaptOffer =>
      '새 모델은 사용자 모델로 한 번 AI 맞춤 설정이 필요해요(호출당 과금, 파라미터·동작 이름만 전송하며 모델 파일은 보내지 않아요). 이후 가져오는 모델은 자동으로 맞추며 메뉴에서 끌 수 있어요.';

  @override
  String get companionAdaptOfferYes => '맞추기';

  @override
  String get companionAdaptOfferNo => '나중에';

  @override
  String get companionAdaptNote => '어디가 어색한가요? (선택 사항)';

  @override
  String get companionAdaptNoteHint => '예: 머리를 쓰다듬어도 반응이 없어요, 기쁠 때 얼굴이 어두워져요';

  @override
  String get companionAdaptRun => 'AI로 맞추기';

  @override
  String get companionAdaptUndo => '맞춤 설정 되돌리기';

  @override
  String get companionAdaptAuto => '새 모델을 가져올 때 자동으로 맞추기';

  @override
  String get companionAdaptStart => '이 새 몸에 잠깐 적응해 볼게요…';

  @override
  String get companionAdaptDone => '됐어요, 이제 이 몸에 익숙해졌어요.';

  @override
  String companionAdaptDoneNote(String note) {
    return '됐어요, 이제 이 몸에 익숙해졌어요. $note';
  }

  @override
  String get companionAdaptUndone => '네, 원래 모습으로 되돌렸어요.';

  @override
  String get companionAdaptNoKey => '사용자 모델로 맞추려면 먼저 설정에서 API 키를 입력해 주세요.';

  @override
  String companionAdaptFailed(String reason) {
    return '이번에는 잘 맞지 않았어요 ($reason). 메뉴의 \'이 모델에 맞추기\'에서 다시 시도할 수 있어요.';
  }

  @override
  String get companionAdaptUnreadable => '모델 응답을 이해하지 못했어요';

  @override
  String get companionAdaptEmpty => '모델이 알맞은 매핑을 찾지 못했어요';

  @override
  String get companionAdaptNetwork => '네트워크 연결 오류';

  @override
  String get companionMemoryMigrationPending => '이전 기억을 아직 모두 옮기지 못했어요. 원본 데이터는 그대로 보존되어 있으니 잠시 후 다시 시도해 주세요.';

  @override
  String get companionMemoryWaiting => '아직 기억을 정리하는 중이에요. 원래 말씀은 휴대폰에 안전하게 보관되어 있어요.';

  @override
  String get companionMemoryWidgetPending => '위젯에 남아 있는 이전 문구는 곧 지워져요.';

  @override
  String get companionMemoryConfiguration => '현재 채널에서는 새 기억을 자동으로 저장할 수 없어요. 원래 말씀은 보관되어 있으며 기억을 직접 수정할 수 있어요.';

  @override
  String get companionMemoryWording => '문구만 수정';

  @override
  String get companionMemoryPin => '상단 고정';

  @override
  String get companionMemoryUnpin => '고정 해제';

  @override
  String get companionMemoryConfirmReality => '내 실제 현실 정보임';

  @override
  String get companionMemorySources => '내가 한 원래 말';

  @override
  String get companionMemoryEditSource => '이 원문 수정';

  @override
  String get companionMemoryDeleteSource => '휴대폰 원문 삭제';

  @override
  String get companionMemoryDeleteSourceHint => '이 휴대폰의 원문과 이에만 의존하는 기억을 삭제해요. 호스트의 이전 채팅과 별도 사본은 영향을 받지 않아요.';

  @override
  String get companionMemoryNoSource => '직접 작성한 항목이거나 원래 출처를 더 이상 찾을 수 없어요.';

  @override
  String get companionMemoryCleanupUnknown => '삭제해야 할 원문을 모두 확인할 수 없어 이번에는 삭제하지 않았어요.';

  @override
  String get companionMemoryTooLong => '원문이 너무 길어 이 버전에서는 자동으로 추출하지 않았어요';

  @override
  String get companionMemoryNotExtracted => '이 묶음은 자동으로 기억에 저장되지 않았어요';

  @override
  String get companionMemoryPending => '아직 자동 정리 전이에요';

  @override
  String get companionMemorySourceKept => '원문 보관됨';

  @override
  String get companionMemoryDisplayOnly => '이전 기록, 열람용으로만 보관';

  @override
  String get companionMemoryCancelled => '계획 취소됨';

  @override
  String get companionMemoryLess => '먼저 덜 꺼내기';

  @override
  String get companionMemoryNever => '먼저 꺼내지 않기';

  @override
  String get companionMemoryNormal => '앞으로 이야기해도 됨';

  @override
  String get companionMemoryCancelPlan => '이 계획 취소';

  @override
  String get companionMemoryActions => '이 기억의 옵션';

  @override
  String get companionMemoryWhich => '어느 일을 말씀하시는 거예요?';

  @override
  String get companionMemoryForgotten => '네, 잊어버릴게요.';

  @override
  String get companionMemoryNeverDone => '네, 이제 먼저 꺼내지 않을게요.';

  @override
  String get companionMemoryLessDone => '네, 덜 언급하도록 할게요.';

  @override
  String get companionMemoryNormalDone => '좋아요, 이야기하고 싶을 때 언제든 말해요.';

  @override
  String get companionMemoryCancelledDone => '네, 그럼 따로 기다리며 묻지 않을게요.';

  @override
  String get companionMemoryCorrected => '아, 제가 헷갈렸네요.';

  @override
  String get companionMemoryHostSourceRemaining => '휴대폰 원문은 삭제했어요. 호스트의 이전 채팅은 남아 있으니 필요하면 채팅 목록에서 삭제해 주세요.';

  @override
  String get companionMemoryHostRestarted => '호스트가 방금 재시작되었어요. 방금 메시지는 보관되어 있으니 전송을 한 번 더 눌러 이어가세요.';

  @override
  String get companionMemoryUsage => '모델 사용량';

  @override
  String get companionMemoryUsageHint =>
      '최근 기록된 컴패니언 호출 내역이에요. \'알 수 없음\'은 무료를 뜻하지 않으며, 비용은 공개 단가 기준 추정치로 실제 청구서와 다를 수 있어요.';

  @override
  String get companionMemoryUsageUnknown => '알 수 없음';

  @override
  String get companionMemoryUsageExtract => '기억 추출';

  @override
  String get companionMemoryUsageOrganize => '기억 정리';

  @override
  String get companionMemoryUsageChat => '채팅';

  @override
  String get companionMemoryUsageWaiting => '이번 사용량 기록을 기다리는 중이에요';

  @override
  String get companionMemoryUsageIncomplete => '이번 사용량 범위가 아직 완전하지 않아요. 확인된 기록은 유지돼요';

  @override
  String get companionMemoryUsageInput => '비캐시 입력';

  @override
  String get companionMemoryUsageCacheRead => '캐시 읽기';

  @override
  String get companionMemoryUsageCacheWrite => '캐시 쓰기';

  @override
  String get companionMemoryUsageOutput => '출력';

  @override
  String get companionMemoryUsageCost => '예상 비용';

  @override
  String get companionMemoryUsageNotSent => '로컬에서 미전송';

  @override
  String get companionMemoryUsageEmpty => '아직 기록된 사용량이 없어요';

  @override
  String get companionMemoryHostUnsupported => '이 호스트 버전이 오래되어 그녀의 기억을 저장할 수 없어요. 호스트를 업데이트해 주세요.';

  @override
  String get companionMemoryPostponedDone => '네, 새 일정이 정해지면 그때 다시 이야기해요.';

  @override
  String get companionTasksTitle => '부탁한 일';

  @override
  String get companionTasksEmpty => '아직 부탁하신 일이 없어요.';

  @override
  String get companionTasksEarlier => '이전 부탁한 일';

  @override
  String get companionTaskMissing => '이 항목은 이제 찾을 수 없어요.';

  @override
  String get companionTaskChanged => '이 일은 나중에 변경되어 최신 내용으로 진행하고 있어요.';

  @override
  String get companionReminderEdit => '알림 수정';

  @override
  String get companionReminderCancel => '알림 끄기';

  @override
  String get companionReminderText => '알려 드릴 내용';

  @override
  String get companionReminderWhen => '날짜 및 시간';

  @override
  String get companionReminderWhenHint => '예: 2026-11-21 08:00';

  @override
  String get companionReminderZone => '시간대';

  @override
  String get companionReminderZoneHint => '예: Asia/Seoul 또는 +09:00';

  @override
  String get companionReminderQueued => '네, 알림 요청을 기록했어요. 아직 설정 완료는 확인되지 않았어요.';

  @override
  String get companionReminderDone => '설정해 두었어요. 제시간에 알려 드릴게요.';

  @override
  String get companionReminderUnknown => '이 알림이 제대로 등록되었는지 확실하지 않아요. 시스템 알람을 한 번 확인해 주실래요?';

  @override
  String get companionReminderFailed => '죄송해요, 이 알림은 설정하지 못했어요.';

  @override
  String get companionReminderCancelled => '네, 이 알림은 울리지 않게 취소했어요.';

  @override
  String get companionReminderTextMissing => '무엇을 알려 드리면 될까요?';

  @override
  String get companionReminderDateMissing => '어느 날에 알려 드릴까요?';

  @override
  String get companionReminderTimeMissing => '그날 몇 시에 알려 드릴까요?';

  @override
  String get companionReminderZoneMissing => '어느 시간대를 기준으로 할까요?';

  @override
  String get companionReminderGap => '그날은 서머타임으로 해당 시각을 건너뛰어요. 다른 시간으로 골라 주실래요?';

  @override
  String get companionReminderOverlap => '그날은 해당 시각이 두 번 있어요. 어느 쪽으로 할까요?';

  @override
  String get companionReminderFirst => '첫 번째';

  @override
  String get companionReminderSecond => '두 번째';

  @override
  String get companionReminderNotificationsMissing =>
      '설정해 두었어요! 다만 시스템 알림이 꺼져 있어 제시간에 알려 드릴 수 없어요. 시스템 설정에서 알림을 켜 주세요.';

  @override
  String get companionReminderChannelMissing => '설정해 두었어요! 다만 \'알림\' 채널이 꺼져 있어 울리지 않아요. 시스템 설정에서 켜 주세요.';

  @override
  String get companionReminderGroupMissing => '설정해 두었어요! 다만 알림 그룹이 꺼져 있어 울리지 않아요. 시스템 설정에서 켜 주세요.';

  @override
  String get companionReminderTimePassed => '약속한 시간이 이미 지나서 뒤늦게 울리지 않았어요.';

  @override
  String get companionReminderInvalidTime => '시간을 잘 이해하지 못했어요. 날짜와 시각, 시간대를 한 번 더 알려 주실래요?';

  @override
  String get companionReminderCancelUnknown => '취소 요청은 기록했지만 알림이 실제로 해제되었는지는 아직 확인하지 못했어요.';

  @override
  String get companionReminderWhich => '어느 알림을 말씀하시는 거예요? \'부탁한 일\'에서 눌러 알려 주세요.';

  @override
  String get companionReminderSyntax => '언제 알려 드릴지 말씀해 주세요. 예: \'내일 아침 8시에 신분증 챙기라고 알려 줘\'.';

  @override
  String get companionReminderSaveFailed => '방금 저장하지 못했어요. 작성하신 내용은 그대로 있으니 다시 시도해 볼까요?';

  @override
  String get companionReminderSettings => '시스템 설정 열기';

  @override
  String get companionReminderCheck => '새로고침';

  @override
  String get companionReminderUnknownNotification => '이 알림은 이미 울렸을 수도 있어요. 확실하지 않아요.';

  @override
  String companionReminderUnhandled(String text) {
    return '이 부분은 아직 도와드리기 어려워요: $text';
  }

  @override
  String companionReminderCancelSource(String text) {
    return '\'$text\' 알림 취소';
  }

  @override
  String get companionReminderNotHere => '이 알림은 이 휴대폰에서 설정한 게 아니라 여기서 수정하거나 취소할 수 없어요.';

  @override
  String get companionReminderPlatformUnavailable => '지금은 휴대폰의 알림을 확인할 수 없어요. 잠시 뒤에 다시 볼까요?';

  @override
  String get companionReminderPastRegistration => '이전에 설정된 적이 있어요.';

  @override
  String get companionLookupAccepted => '네, 찾아보고 결과를 \'부탁한 일\'에 남겨 둘게요.';

  @override
  String get companionLookupSyntax => '어느 기관과 어느 날짜를 찾아볼까요? 정식 명칭과 날짜를 알려 주세요.';

  @override
  String get companionLookupDateMissing => '어느 날을 확인할까요? 구체적인 날짜를 알려 주세요.';

  @override
  String get companionLookupZoneMissing => '그곳은 어느 시간대인가요? 날짜와 시간대를 함께 알려 주세요.';

  @override
  String get companionLookupWhich => '어느 조회를 취소할까요? \'부탁한 일\'에서 선택해 주세요.';

  @override
  String get companionLookupQueued => '찾아보고 있어요. 잠시만 기다려 주세요.';

  @override
  String get companionLookupDone => '찾았어요. 확인한 출처는 아래에 두었어요.';

  @override
  String get companionLookupPartial => '일부는 찾았지만 그날 상황은 아직 확실하지 않아요.';

  @override
  String get companionLookupFailed => '이번에는 믿을 만한 근거를 찾지 못해 단정할 수 없어요.';

  @override
  String get companionLookupUnknown => '이번에는 명확한 결과를 얻지 못했어요. 당장은 중복으로 다시 찾지 않을게요.';

  @override
  String get companionLookupCancelled => '네, 조회하지 않을게요.';

  @override
  String get companionLookupCancelUnknown => '중단 요청은 기록했지만 기존 조회가 멈췄는지는 아직 확인하지 못했어요.';

  @override
  String get companionLookupUnavailable => '지금은 조회할 곳에 연결할 수 없어 결과를 얻지 못했어요.';

  @override
  String get companionLookupDeadline => '약속한 시간이 지나 여기까지만 조회하고 멈췄어요.';

  @override
  String get companionLookupInputLimit => '자료가 너무 많아 한 번에 다 읽을 수 없어요. 먼저 확인한 출처를 보여 드릴게요.';

  @override
  String get companionLookupQueryLong => '이름이 조금 길어요. 헷갈리지 않으면서 더 짧은 이름으로 알려 주실래요?';

  @override
  String get companionLookupAnswerIncomplete => '자료는 찾았지만 아직 정리하지 못했어요. 먼저 출처를 보여 드릴게요.';

  @override
  String get companionLookupNotHere => '이 휴대폰에서 조회한 항목이 아니라 여기서는 결과만 보여 드릴 수 있어요.';

  @override
  String get companionLookupSources => '확인한 출처';

  @override
  String get companionLookupSearchOnly => '검색 요약만 확인했고 페이지는 직접 열지 않았어요';

  @override
  String get companionLookupNoTitle => '제목 없음';

  @override
  String get companionLookupCancel => '조회 취소';

  @override
  String get companionLookupSaveFailed => '방금 처리하지 못했어요. 잠시 뒤에 다시 시도해 볼까요?';

  @override
  String companionLookupCancelSource(String name) {
    return '\'$name\' 조회 취소';
  }

  @override
  String companionLookupObservedAt(String time) {
    return '$time 기준 확인';
  }

  @override
  String companionLookupViewSources(String name) {
    return '출처 보기 · $name';
  }

  @override
  String get companionNotesTitle => '노트를 할 일 목록으로 정리';

  @override
  String get companionNotesView => '자세히 보기';

  @override
  String get companionNotesSyntax => '어느 날의 노트를 정리할지, 자리를 비워도 계속할지 정한 뒤 폴더를 선택해 주세요.';

  @override
  String get companionNotesDateMissing => '날짜, 시간대 또는 마감 시간이 아직 불분명해요. 한 번 더 알려 주실래요?';

  @override
  String get companionNotesConnect => '먼저 노트가 있는 컴퓨터에 연결한 뒤 폴더를 선택해 주세요.';

  @override
  String get companionNotesOriginalHost => '이 작업은 원래 사용하던 컴퓨터에 있어요. 다시 연결하면 이어서 확인할게요.';

  @override
  String get companionNotesUnavailable => '이 컴퓨터에서는 지금 이 작업을 처리할 수 없어요.';

  @override
  String get companionNotesNoDirectory => '아직 폴더를 선택하지 않아 시작하지 않았어요.';

  @override
  String get companionNotesChooseDirectory => '노트 폴더 선택';

  @override
  String get companionNotesChooseOutput => '저장할 폴더 선택';

  @override
  String get companionNotesKeepDirectory => '기존 노트 폴더 유지';

  @override
  String get companionNotesKeepOutput => '기존 저장 폴더 유지';

  @override
  String get companionNotesWhich => '어느 노트 정리를 취소할까요? \'부탁한 일\'에서 선택해 주세요.';

  @override
  String get companionNotesQueued => '기록해 두었어요. 컴퓨터가 이어받기를 기다리고 있어요.';

  @override
  String get companionNotesRunning => '컴퓨터가 작업을 넘겨받았어요. 결과는 아직 나오지 않았어요.';

  @override
  String get companionNotesDone => '정리를 마쳤어요. 할 일 목록을 새 파일로 저장했으니 눌러서 확인해 보세요.';

  @override
  String get companionNotesPartial => '일부만 정리하고 멈췄어요. 지금까지 정리된 내용을 먼저 보실 수 있어요.';

  @override
  String get companionNotesFailed => '이번에는 정리를 마치지 못했어요.';

  @override
  String get companionNotesWaiting => '아직 진행할 수 없어 요청을 여기에 남겨 두었어요.';

  @override
  String get companionNotesUnknown => '컴퓨터 쪽 현재 진행 상황을 아직 정확히 알 수 없어요.';

  @override
  String get companionNotesCancelUnknown => '중단 요청은 기록했지만 컴퓨터가 멈췄는지는 아직 확인하지 못했어요. 이미 작성된 파일은 그대로 남아요.';

  @override
  String get companionNotesCancelled => '네, 정리를 멈췄어요. 이미 작성된 파일은 그대로 있어요.';

  @override
  String get companionNotesPauseUnavailable =>
      '자리를 비우면 멈추라고 하셨는데 지금 자리를 비우셨는지 판단할 수 없어 시작하지 않았어요. 자리를 비워도 계속 진행하도록 바꿀까요?';

  @override
  String get companionNotesOpportunityLost => '컴퓨터가 오프라인이었고 기다리지 말라고 하셔서 진행하지 못했어요. 계속 원하시면 다시 말씀해 주세요.';

  @override
  String get companionNotesDeadline => '약속한 마감 시간이 지나 더 이상 진행하지 않을게요.';

  @override
  String get companionNotesOriginalPending => '컴퓨터가 변경 내용을 받았어요. 정리할 때까지 잠시 기다려 주세요.';

  @override
  String get companionNotesSaveFailed => '방금 처리하지 못했어요. 작업은 그대로 있으니 잠시 뒤에 다시 시도해 볼까요?';

  @override
  String get companionNotesModifiedDay => '그날 수정된 노트(Markdown/텍스트)를 원본은 건드리지 않고 한 페이지의 할 일 목록으로 정리해요.';

  @override
  String get companionNotesNoInputs => '그날 이 폴더에서 수정된 노트가 없어 할 일 목록을 만들지 않았어요.';

  @override
  String get companionNotesOutputExists => '같은 이름의 파일이 이미 있어 덮어쓰지 않았어요. 새 파일 이름을 정해 주세요.';

  @override
  String get companionNotesFileCountLimit => '조건에 맞는 노트가 20개를 넘어 조금 많아요. 더 작은 폴더를 고르거나 나눠서 진행할까요?';

  @override
  String get companionNotesFileSizeLimit => '64 KiB를 넘는 노트가 있어 너무 길어요. 절반만 읽고 싶지 않으니 범위를 조금 좁혀 볼까요?';

  @override
  String get companionNotesTotalSizeLimit => '노트 전체 용량이 256 KiB를 넘어 조금 많아요. 범위를 좁히거나 나눠서 진행할까요?';

  @override
  String get companionNotesModelLimit => '노트가 너무 많아 한 번에 다 읽을 수 없어요. 절반만 읽고 싶지 않으니 범위를 좁혀 볼까요?';

  @override
  String get companionNotesPause => '자리를 비우면 일시 중지';

  @override
  String get companionNotesForegroundStart => '여기서 계속하기';

  @override
  String get companionNotesForegroundReady => '함께 계실 때 컴퓨터가 작업하고, 자리를 비우면 잠시 멈췄다가 돌아오면 진행 상황을 확인해요.';

  @override
  String get companionNotesForegroundUnknown => '컴퓨터의 현재 진행 상황을 아직 확인하지 못했어요. 새로고침해 확인해 보세요.';

  @override
  String get companionNotesContinue => '자리를 비워도 계속 진행';

  @override
  String get companionNotesAllowQueue => '컴퓨터가 오프라인이면 온라인이 될 때까지 대기';

  @override
  String get companionNotesNoQueue => '컴퓨터가 오프라인이면 기다리지 않음';

  @override
  String get companionNotesApproval => '계속 진행하려면 컴퓨터 쪽에서 승인이 필요해요.';

  @override
  String get companionNotesOpenFile => '할 일 목록 보기';

  @override
  String get companionNotesFileMissing => '이 파일을 더 이상 찾을 수 없고 다시 생성하지 않았어요.';

  @override
  String get companionNotesFileChanged => '이 파일은 나중에 수정되어 제가 처음 작성한 내용과 달라졌어요.';

  @override
  String get companionNotesFileUnknown => '지금은 이 파일을 열 수 없어요.';

  @override
  String get companionNotesCancel => '정리 취소';

  @override
  String get companionNotesEdit => '수정하기';

  @override
  String get companionNotesDate => '어느 날의 노트';

  @override
  String get companionNotesFilename => '새 파일 이름(.md 또는 .txt)';

  @override
  String get companionNotesDeadlineField => '새 마감 시간(비워 두면 유지)';

  @override
  String get companionNotesClearDeadline => '마감 시간 없음';

  @override
  String get companionNotesKeepDeadline => '기존 마감 시간 유지';

  @override
  String companionNotesSourceDirectory(String path) {
    return '노트 폴더: $path';
  }

  @override
  String companionNotesOutputDirectory(String path) {
    return '저장 위치: $path';
  }

  @override
  String companionNotesDue(String time) {
    return '$time까지 완료';
  }

  @override
  String companionNotesCancelSource(String name) {
    return '\'$name\' 노트 정리 취소';
  }

  @override
  String companionNotesAmendSource(
    String date,
    String name,
    String deadline,
    String afterExit,
    String queue,
    String source,
    String output,
  ) {
    return '노트 정리 변경: $date 노트, \'$name\' 파일로 저장, 마감 시간: $deadline; $afterExit; $queue; $source; $output.';
  }

  @override
  String get companionNotesRetry => '컴퓨터에서 이어서 진행';

  @override
  String get companionNotesSubmitSaved => '지금 컴퓨터로 전달';

  @override
  String get companionNotesResendOriginal => '컴퓨터로 다시 전달';

  @override
  String get companionNotesResendCancel => '컴퓨터에 중단 다시 요청';

  @override
  String get companionNotesResendAmend => '변경 내용을 컴퓨터로 다시 전송';

  @override
  String get companionMapChoose => '어느 지도 앱으로 열까요?';

  @override
  String get companionMapSystemChoice => '시스템에서 직접 선택';

  @override
  String get companionMapDone => '주소를 지도 앱에 전달했어요.';

  @override
  String get companionMapUnknown => '지도 앱이 열렸는지 확실하지 않아 자동으로 다시 열지는 않을게요.';

  @override
  String get companionMapCancelled => '열기를 취소했어요(지도가 이미 열렸다면 그대로 유지돼요).';

  @override
  String get companionMapUnavailable => '지금은 지도를 사용할 수 없어요. 주소는 남아 있으니 복사할 수 있어요.';

  @override
  String get companionMapNotHere => '이전 기록이에요. 필요하면 주소를 복사하거나 다시 열 수 있어요.';

  @override
  String get companionMapFailed => '지도를 열지 못했어요. 여기 있는 주소를 복사할 수 있어요.';

  @override
  String get companionMapChoiceWaiting => '앱 선택 창이 열렸지만 어느 지도 앱에 주소가 전달되었는지는 아직 확실하지 않아요.';

  @override
  String get companionMapWaiting => '이번에는 아직 지도를 열지 못했어요. 주소는 보관되어 있어요.';

  @override
  String get companionMapQueued => '주소를 기록했어요. 아직 지도를 열지 않았어요.';

  @override
  String get companionMapSyntax => '전체 주소를 하나 알려 주세요. 예: 지도에서 \'서울특별시 중구 세종대로 110\' 열기(주소가 여러 개면 하나만 골라 주세요).';

  @override
  String get companionMapWhich => '어느 주소를 수정하거나 다시 열까요? \'부탁한 일\'에서 선택해 주세요.';

  @override
  String get companionMapNoTarget => '이번에는 지도를 선택하지 않아 열지 않았어요.';

  @override
  String get companionMapSaveFailed => '지도가 열렸는지 확인하지 못했어요. 자동으로 다시 시도하지 않을게요.';

  @override
  String companionMapTarget(String label) {
    return '선택한 지도: $label';
  }

  @override
  String get companionMapCopy => '원본 주소 복사';

  @override
  String get companionMapView => '주소 보기';

  @override
  String get companionMapReopen => '다시 열기';

  @override
  String get companionMapCancel => '이번 열기 취소';

  @override
  String get companionMapReopenSource => '이 주소를 지도에서 다시 열기';

  @override
  String get companionMapCancelSource => '이 주소의 지도 열기 취소';

  @override
  String get companionFindTitle => '원고 찾기';

  @override
  String get companionFindSyntax => '어느 폴더(현재 단계만), 어느 날짜에 수정된 원고인지, 자리를 비워도 계속할지 알려 주세요. 마감 시간이 있으면 함께 말씀해 주세요.';

  @override
  String get companionFindWhich => '어느 원고 찾기를 멈출까요? \'부탁한 일\'에서 선택할 수 있어요.';

  @override
  String get companionFindConnect => '이 컴퓨터에서 아직 폴더를 선택한 적이 없어요. 먼저 컴퓨터에 연결해 폴더를 선택해 주세요.';

  @override
  String get companionFindSavedDirectory => '이전에 사용한 폴더 선택';

  @override
  String get companionFindSeven => '말씀하신 7시는 오전인가요, 오후인가요?';

  @override
  String get companionFindMorningSeven => '오전 07:00';

  @override
  String get companionFindEveningSeven => '오후 19:00';

  @override
  String get companionFindDeadlineMissing => '마감 시간이 아직 정해지지 않아 이번 찾기를 시작하지 않았어요.';

  @override
  String companionFindChooseDirectory(String name) {
    return '\'$name\' 폴더 선택';
  }

  @override
  String get companionFindChooseAgain => '폴더 다시 선택';

  @override
  String get companionFindKeepDirectory => '기존 폴더 유지';

  @override
  String get companionFindUnavailable => '이 컴퓨터에서는 아직 원고를 찾고 열 수 없어요.';

  @override
  String get companionFindNoDirectory => '아직 폴더를 선택하지 않아 이번 찾기를 시작하지 않았어요.';

  @override
  String get companionFindDone => '찾기를 마쳤어요. 결과는 아래에 있어요.';

  @override
  String get companionFindPartial => '전체를 다 찾지는 못했어요. 찾은 원고와 아직 확인하지 못한 항목은 아래에 있어요.';

  @override
  String get companionFindFailed => '이번 찾기를 마치지 못했어요. 이전 기록은 그대로 남아 있어요.';

  @override
  String get companionFindWaiting => '아직 이어서 찾을 수 없어요. 잠시 뒤에 다시 확인해 보세요.';

  @override
  String get companionFindCancelled => '찾기를 멈췄어요. 이전에 찾은 목록은 그대로 남아 있어요.';

  @override
  String get companionFindCancelUnknown => '중단 요청은 기록했지만 컴퓨터가 멈췄는지는 아직 확인하지 못했어요. 기존 목록은 남아 있어요.';

  @override
  String get companionFindCancel => '찾기 중지';

  @override
  String get companionFindCancelSource => '이번 원고 찾기 취소';

  @override
  String companionFindAmendSource(
    String date,
    String formats,
    String deadline,
    String afterExit,
    String queue,
    String source,
  ) {
    return '원고 찾기 변경: 현재 폴더에서 $date에 수정된 $formats 파일만 찾기. 마감: $deadline; $afterExit; $queue; $source.';
  }

  @override
  String get companionFindDate => '원고 수정 날짜';

  @override
  String companionFindScope(String formats) {
    return '현재 폴더 단계에서 이 날짜에 수정된 $formats 파일만 찾으며 원본은 수정하지 않아요.';
  }

  @override
  String companionFindSourceDirectory(String path) {
    return '검색 폴더: $path';
  }

  @override
  String get companionFindReport => '이번에 찾은 원고';

  @override
  String get companionFindPreviousReport => '이전에 찾은 원고';

  @override
  String companionFindCoverage(String entries, String supported, String matches) {
    return '총 $entries개 항목 중 선택한 형식 $supported건을 확인했고, 날짜가 일치하는 원고 $matches건을 찾았어요.';
  }

  @override
  String get companionFindEnumerationComplete =>
      '이 폴더 단계의 파일 이름은 모두 확인했어요. 열기 가능 여부는 아래를 확인해 주세요(검색 도중 추가된 파일은 누락될 수 있어요).';

  @override
  String get companionFindEnumerationPartial => '아직 모두 확인하지 못한 항목이 남아 있어요.';

  @override
  String get companionFindEntryLimit => '이번 검색은 최대 200개 항목까지만 확인해요. 나머지는 확인하지 않았어요.';

  @override
  String get companionFindCandidateLimit => '날짜가 일치하는 원고가 20건을 넘어 먼저 20건만 표시했어요.';

  @override
  String get companionFindEmpty => '확인한 범위에서 이 날짜에 수정된 해당 형식의 원고를 찾지 못했어요.';

  @override
  String companionFindGap(String name) {
    return '아직 확인이 필요한 항목: $name';
  }

  @override
  String companionFindModified(String time) {
    return '수정 시각: $time';
  }

  @override
  String get companionFindWasOpenable => '당시에는 열 수 있었어요. 지금 열면 변경 여부를 다시 확인해요.';

  @override
  String get companionFindWasUnreadable => '당시에는 이 원고를 읽지 못했어요.';

  @override
  String get companionFindOpenSource => '이 원본 열기';

  @override
  String get companionFindSourceOffline => '목록은 남아 있어요. 원고를 열려면 원래 컴퓨터에 연결해 주세요.';

  @override
  String get companionFindSourceMissing => '이 원고를 더 이상 찾을 수 없어요. 당시의 검색 목록은 그대로 남아 있어요.';

  @override
  String get companionFindSourceChanged => '이 원고는 교체되거나 수정되어 당시와 같은 파일인지 확인할 수 없어요.';

  @override
  String get companionFindSourceUnreadable => '지금은 이 원고를 온전히 열지 못했어요. 다른 파일로 대체되지는 않았어요.';

  @override
  String get companionFindSourceUnknown => '지금은 이 원고를 열 수 없어요. 원래 컴퓨터에 연결한 뒤 다시 시도해 주세요.';

  @override
  String get companionFindDeadline => '약속한 마감 시간이 지나 새 검색은 시작하지 않으며 기존 결과는 유지돼요.';

  @override
  String get companionFindOriginalPending => '컴퓨터가 변경 내용을 받았으며 기존 검색에 대한 확인이 남아 있어요.';

  @override
  String get companionFindUnknown => '컴퓨터가 요청을 받았는지, 어디까지 찾았는지 아직 확인하지 못했어요.';

  @override
  String get companionCompareTitle => '두 버전 원고 비교';

  @override
  String get companionCompareA => 'A · 이전 원고';

  @override
  String get companionCompareB => 'B · 새 원고';

  @override
  String get companionCompareSyntax => 'A(이전 원고)와 B(새 원고)를 고르고, 컴퓨터가 오프라인일 때 기다릴지, 자리를 비워도 계속할지, 마감 시간이 있다면 함께 알려 주세요.';

  @override
  String get companionCompareWhich => '어느 원고 비교를 멈출까요? 해당 작업을 열어 중지를 눌러 주세요.';

  @override
  String get companionCompareDeadlineMissing => '마감 시각이 아직 확실하지 않아요. 날짜, 시각, 시간대를 정확히 알려 주세요.';

  @override
  String get companionCompareUnavailable => '이 컴퓨터에서는 아직 두 원고를 비교할 수 없어요.';

  @override
  String get companionCompareConnect => '먼저 원래 컴퓨터에 연결해 A(이전 원고)와 B(새 원고)를 선택해 주세요(로컬에 이전 선택 기록이 없어요).';

  @override
  String get companionCompareAmbiguousFile => '이 이름에 해당하는 선택한 원고가 여러 개예요. 원래 컴퓨터에 연결해 다시 선택해 주세요.';

  @override
  String get companionCompareNoInputs => '두 원본 파일이 모두 선택되지 않아 비교를 시작하지 않았어요.';

  @override
  String get companionCompareOriginalHost => '약속한 내용과 기존 결과는 보관돼요. 원래 컴퓨터에 연결한 뒤 다시 확인해 주세요.';

  @override
  String get companionCompareSaveFailed => '이번 비교 결과를 아직 확인하지 못했어요. 잠시 뒤에 이 작업을 다시 확인해 주세요.';

  @override
  String companionCompareSaved(String side) {
    return '이전에 선택한 $side 고르기';
  }

  @override
  String companionCompareChooseDirectory(String side) {
    return '$side 파일이 있는 폴더 선택';
  }

  @override
  String companionCompareFilename(String side) {
    return '$side 파일 이름 입력';
  }

  @override
  String get companionCompareFileLimit =>
      '폴더 안의 정확한 파일 이름을 입력하세요. Markdown/txt 형식만 지원(개당 ≤64 KiB)하며 원본 파일은 절대 수정하지 않아요.';

  @override
  String get companionCompareFilenameMissing => '파일 이름을 입력해 주세요.';

  @override
  String get companionCompareQueued => '두 원고를 기록했어요. 컴퓨터가 이어받기를 기다리고 있어요.';

  @override
  String get companionCompareRunning => '두 원고를 컴퓨터에 넘겼어요. 비교 결과는 아직 나오지 않았어요.';

  @override
  String get companionCompareDone => '두 원고의 비교 결과가 준비되었어요.';

  @override
  String get companionComparePartial => '이번 비교는 일부만 완료되었어요. 확인된 변경 사항과 남은 부분은 아래에 있어요.';

  @override
  String get companionCompareCancelled => '원고 비교를 멈췄어요. 이전에 남겨 둔 비교 결과는 그대로 있어요.';

  @override
  String get companionCompareCancelUnknown => '비교 중단 요청은 기록했지만 컴퓨터가 멈췄는지는 아직 확인하지 못했어요. 기존 결과는 유지돼요.';

  @override
  String get companionCompareWaiting => '지금은 비교를 이어갈 수 없어요. 원래 선택한 두 파일과 약속은 그대로 유지돼요.';

  @override
  String get companionCompareUnknown => '컴퓨터의 진행 상황을 아직 확인하지 못했어요. 자동으로 다시 비교하지는 않을게요.';

  @override
  String get companionCompareFailed => '두 원고 비교를 완료하지 못했어요. 원본 파일은 수정되지 않았어요.';

  @override
  String get companionCompareDeadline => '약속한 마감 시간이 지났어요. 이번 비교는 다른 시간으로 미뤄 진행하지 않아요.';

  @override
  String get companionCompareOriginalPending => '변경 내용은 기록했지만 원래의 두 원고 비교 요청이 아직 전달되지 않았어요.';

  @override
  String get companionCompareReport => '이번 텍스트 비교';

  @override
  String get companionCompareUnfinishedReport => '완료되지 않은 비교';

  @override
  String get companionComparePreviousReport => '이전 텍스트 비교';

  @override
  String get companionCompareUnread => '이 원고를 아직 끝까지 읽지 못했어요.';

  @override
  String get companionCompareChanged => '이 원고를 읽었지만 결과를 정리할 때 원래 파일과 동일한지 확인하지 못했어요.';

  @override
  String get companionCompareIncomplete => '아직 완료되지 않은 부분이 있어요. 확인된 텍스트 변경 사항은 유지돼요.';

  @override
  String get companionCompareIdentical => '이번에 읽은 두 원고에는 텍스트 변경 사항이 없어요.';

  @override
  String companionCompareCoverage(String total, String shown) {
    return '이번 비교에서 총 $total개 그룹의 텍스트 변경을 확인했으며 그중 $shown개를 표시해요.';
  }

  @override
  String get companionCompareSourceOrder => '확인된 변경 사항을 문서 순서대로 나열했어요(연습 우선순위는 아직 정렬되지 않았어요).';

  @override
  String companionCompareDifference(String number) {
    return '텍스트 변경 $number';
  }

  @override
  String get companionCompareNoExcerpt => '이쪽에는 표시할 원문 발췌가 없어요.';

  @override
  String get companionCompareSuggestions => '리허설 제안';

  @override
  String companionComparePractice(String number, String practice) {
    return '변경 $number: $practice';
  }

  @override
  String get companionCompareSuggestionsUnknown => '리허설 제안은 아직 확인되지 않았어요. 확인된 텍스트 변경 사항은 유지돼요.';

  @override
  String get companionCompareSuggestionsMissing => '리허설 제안이 아직 준비되지 않았어요. 확인된 텍스트 변경 사항은 아래에 유지돼요.';

  @override
  String companionCompareParagraph(String range) {
    return '$range번 문단';
  }

  @override
  String companionCompareBetween(String before, String after) {
    return '$before번 문단과 $after번 문단 사이';
  }

  @override
  String companionCompareAfter(String number) {
    return '$number번 문단 뒤';
  }

  @override
  String companionCompareBefore(String number) {
    return '$number번 문단 앞';
  }

  @override
  String companionCompareLines(String range) {
    return '$range번째 줄 부근';
  }

  @override
  String get companionCompareCancel => '비교 중지';

  @override
  String get companionCompareCancelSource => '이번 원고 비교를 취소하고 이미 전달된 비교 결과는 유지해요.';

  @override
  String companionCompareAmendSource(String deadline, String exit, String queue, String inputs) {
    return '원고 비교 변경: $deadline; $exit; $queue; $inputs. 두 원본 파일은 수정하지 마세요.';
  }

  @override
  String get companionCompareChooseAgain => 'A(이전 원고)와 B(새 원고) 다시 선택';

  @override
  String get companionCompareKeepInputs => '원래 선택한 A(이전 원고)와 B(새 원고) 유지';

  @override
  String get companionCompareNewDeadline => '현재 현지 시간대를 기준으로 계산해요. 비워 두면 기존 마감 시간을 유지해요.';

  @override
  String get companionReceiptTitle => '영수증 정리';

  @override
  String get companionReceiptSyntax => '영수증 4장, 새 통합 문서 이름, 자리를 비워도 계속할지 알려 주세요. 기존 파일은 절대 덮어쓰지 않고 새 파일만 만들어요.';

  @override
  String get companionReceiptUnavailable => '이 컴퓨터에서는 아직 이 영수증 표를 정리할 수 없어요.';

  @override
  String get companionReceiptConnect => '원래 컴퓨터에 다시 연결해 영수증 4장과 저장 폴더를 모두 골라 주세요. 선택하지 않은 파일은 임의로 추측하지 않아요.';

  @override
  String get companionReceiptWhich => '어느 영수증 표 정리를 멈출까요? 해당 작업으로 들어가 취소해 주세요.';

  @override
  String get companionReceiptSaveFailed => '이번 요청을 제대로 전달하지 못했어요. 입력한 내용은 보관되어 있으니 나중에 다시 시도해 보세요.';

  @override
  String get companionReceiptOriginalHost => '이어서 진행하거나 결과를 보려면 원래 컴퓨터에 다시 연결해 주세요.';

  @override
  String get companionReceiptNoInputs => '영수증 4장과 저장 폴더가 모두 선택되지 않아 아직 컴퓨터로 넘기지 않았어요.';

  @override
  String companionReceiptInput(String index) {
    return '$index번 영수증';
  }

  @override
  String companionReceiptSavedInput(String index) {
    return '이전에 선택한 $index번 영수증 고르기';
  }

  @override
  String companionReceiptChooseDirectory(String index) {
    return '$index번 영수증이 있는 폴더를 선택하세요';
  }

  @override
  String companionReceiptFilename(String index) {
    return '$index번 영수증 파일 이름';
  }

  @override
  String companionReceiptFormats(String formats) {
    return '이 컴퓨터는 $formats 형식(개당 ≤4 MiB)을 읽을 수 있어요. 선택한 폴더 안의 파일 이름을 입력하세요.';
  }

  @override
  String get companionReceiptSavedOutput => '새 통합 문서를 이전에 선택한 어느 폴더에 저장할까요?';

  @override
  String get companionReceiptQueued => '휴대폰에 기록해 두었어요. 아직 컴퓨터에는 넘기지 않았어요.';

  @override
  String get companionReceiptRunning => '컴퓨터가 요청을 넘겨받았어요. 아직 완성된 표는 없어요.';

  @override
  String get companionReceiptDone => '새 통합 문서를 작성했고 약속한 항목을 모두 확인했어요.';

  @override
  String get companionReceiptPartial => '새 통합 문서를 작성했으며 확인되지 않은 항목은 표 안에 표시해 두었어요.';

  @override
  String get companionReceiptCancelled => '이후 작업은 멈췄어요. 이미 작성된 통합 문서는 그대로 남아요.';

  @override
  String get companionReceiptFailed => '이번에는 제출 가능한 새 통합 문서를 만들지 못했어요. 지금까지 확인된 내용은 아래에 보관돼요.';

  @override
  String get companionReceiptWaiting => '필요한 조건을 기다리고 있어 아직 통합 문서가 완성되지 않았어요.';

  @override
  String get companionReceiptUnknown => '통합 문서가 작성되었는지 아직 확실하지 않아요. 새로 만들기 전에 기존 작업을 먼저 확인해 주세요.';

  @override
  String get companionReceiptCancelUnknown => '이후 단계 중단 요청은 기록했어요. 방금 표 작성이 끝났는지는 원래 컴퓨터에서 확인해야 해요.';

  @override
  String get companionReceiptNoFields => '영수증 4장에서 확인 가능한 항목을 찾지 못해 빈 통합 문서를 만들지 않았어요.';

  @override
  String get companionReceiptOutputExists => '같은 이름의 파일이 이미 있어 덮어쓰지 않았어요. 새 파일 이름을 알려 주세요.';

  @override
  String get companionReceiptDeadline => '약속한 마감 시간이 지나 새로 정리하지 않아요. 이전 결과는 그대로 볼 수 있어요.';

  @override
  String get companionReceiptOriginalPending => '컴퓨터가 원래 요청을 모두 받지 못해 아직 표 작성을 시작하지 않았어요.';

  @override
  String get companionReceiptReport => '확인된 영수증 항목';

  @override
  String get companionReceiptPreviousReport => '이전에 확인된 영수증 항목';

  @override
  String companionReceiptCoverage(String count) {
    return '4장 중 $count장에서 확인된 항목이 있어요.';
  }

  @override
  String get companionReceiptImageScope => 'PDF 텍스트 레이어만 읽었어요. 이미지 안의 날짜와 항목은 확인할 수 없어요.';

  @override
  String get companionReceiptUnread => '이 원본 파일을 아직 끝까지 읽지 못했어요.';

  @override
  String get companionReceiptParseFailed => '이 원본 파일의 텍스트를 온전히 추출하지 못했어요.';

  @override
  String get companionReceiptChanged => '제출 전 원래 파일과 동일한지 확인하지 못해 이 행은 미확인으로 남겨 두었어요.';

  @override
  String get companionReceiptDate => '날짜';

  @override
  String get companionReceiptItem => '항목';

  @override
  String get companionReceiptAmount => '금액';

  @override
  String companionReceiptUnverified(String reason) {
    return '미확인: $reason';
  }

  @override
  String get companionReceiptFieldUnknown => '원문만으로는 이 항목을 확정할 수 없어요';

  @override
  String companionReceiptSourcePosition(String from, String to) {
    return '$from–$to번째 줄';
  }

  @override
  String companionReceiptPdfPosition(String page, String from, String to) {
    return '$page페이지, 추출 텍스트 $from–$to번째 줄';
  }

  @override
  String companionReceiptOpenWorkbook(String name) {
    return '$name 열기';
  }

  @override
  String get companionReceiptOpenFailed => '지금은 그 통합 문서를 열 수 없어요. 완료 기록은 유지되며 자동으로 다시 만들지 않아요.';

  @override
  String get companionReceiptChooseAgain => '영수증 4장 다시 선택';

  @override
  String get companionReceiptKeepInputs => '기존 영수증 4장 유지';

  @override
  String get companionReceiptOutputName => '새 통합 문서 파일 이름(.xlsx)';

  @override
  String get companionReceiptCancelSource => '이번 영수증 정리를 취소해 남은 작업은 멈추고, 이미 작성된 통합 문서는 유지해요.';

  @override
  String companionReceiptAmendSource(
    String name,
    String deadline,
    String afterExit,
    String queue,
    String inputs,
    String output,
  ) {
    return '이번 영수증 정리를 새 파일 \'$name\' 생성으로 변경; 마감: $deadline; 자리를 비운 뒤: $afterExit; 컴퓨터 대기: $queue; 원본: $inputs; 저장 폴더: $output.';
  }

  @override
  String get companionReceiptNoText => '사용 가능한 텍스트 레이어를 읽지 못했어요. 이미지 안의 항목은 아직 확인되지 않았어요.';

  @override
  String get companionReceiptPassword => '원본 파일에 비밀번호가 걸려 있어 읽지 못했어요.';

  @override
  String get companionReceiptPdfUnavailable => '이 컴퓨터에서는 아직 PDF 텍스트를 추출할 수 없어요.';

  @override
  String get companionReceiptLimit => '이번 작업에서 읽을 수 있는 용량, 페이지 수 또는 텍스트 범위를 초과했어요.';

  @override
  String get companionReceiptDateUnknown => '확인 가능한 완전한 날짜가 없거나 날짜가 모호해요.';

  @override
  String get companionReceiptItemUnknown => '확인 가능한 명확한 항목이 없어요.';

  @override
  String get companionReceiptAmountUnknown => '금액이나 통화를 확인할 수 없어요.';

  @override
  String get companionReceiptKeepOutput => '기존 저장 폴더 유지';

  @override
  String get companionReceiptPriorResult => '이전 약속으로 작성된 통합 문서는 찾았어요. 새 약속은 아직 완료되지 않았어요.';

  @override
  String get companionLegacyConversation => '이전 대화(캐릭터 미기록)';

  @override
  String get companionScreen => '화면 함께 보기';

  @override
  String get companionScreenHint => '화면을 함께 보다가 흥미로운 게 보이면 한마디 건네요. 스크린샷과 화면 원문은 저장하지 않아요.';

  @override
  String get companionScreenSwitch => '화면을 함께 보게 하기';

  @override
  String get companionScreenNeedsAccess => '먼저 휴대폰 제어의 접근성을 켜거나 화면 녹화를 허용해 주세요';

  @override
  String get companionScreenAllowProjection => '화면 녹화 허용';

  @override
  String get companionScreenOpenAccessibility => '접근성 켜기(권장)';

  @override
  String get companionScreenOpenAccessibilityHint => '화면을 더 정확하게 읽고 이미지도 볼 수 있어요';

  @override
  String companionScreenMuted(String time) {
    return '$time까지 조용히 있을게요';
  }

  @override
  String get companionScreenUnmute => '지금 다시 켜기';

  @override
  String get companionScreenStatusOff => '꺼짐';

  @override
  String companionScreenStatusWatching(String frequency) {
    return '보는 중 · $frequency';
  }

  @override
  String get companionScreenStatusBlind => '화면이 보이지 않아요. 눌러서 권한을 허용해 주세요';

  @override
  String get companionScreenStatusAway => '먼저 \'항상 곁에 있기\'를 켜 주세요';

  @override
  String get companionScreenVision => '화면 이미지도 함께 보기';

  @override
  String get companionScreenVisionHint =>
      '텍스트뿐만 아니라 화면 이미지와 최근 대화 몇 마디를 이미지 인식 모델로 보내 자연스럽게 대화를 이어 가요. 전송 전 기기에서 개인정보를 검사하며 이미지는 저장하지 않아요.';

  @override
  String get companionScreenVisionTextOnly => '현재 캡처 방식에서는 텍스트만 읽을 수 있어요. 이미지를 보려면 접근성 스크린샷과 기기 내 OCR을 켜야 해요.';

  @override
  String get companionScreenVisionModel => '화면 이미지 인식 모델';

  @override
  String get companionScreenMemory => '함께 본 화면도 기억하기';

  @override
  String get companionScreenMemoryHint => '함께 본 장면, 그녀가 건넨 말, 당신의 답장이 두 사람의 공동 추억과 그녀의 일기로 기록돼요';

  @override
  String get companionScreenMemoryNotSaved => '이 선택을 저장하지 못했어요. 앱을 다시 시작하면 원래대로 돌아갈 수 있어요';

  @override
  String get companionScreenVisionChoose => '이미지를 지원하는 모델 선택';

  @override
  String get companionScreenVisionAvailable => '현재 모델은 이미지를 지원해요. 기기 내 OCR이 켜져 있을 때만 전송하며 저장하지 않아요.';

  @override
  String get companionScreenVisionChecking => '선택한 모델을 확인 중이에요. 당분간 텍스트만 사용해요';

  @override
  String get companionScreenVisionUnavailable => '현재 연결이나 모델은 이미지를 지원하지 않아 화면 보기에서 텍스트만 사용해요';

  @override
  String get companionScreenFrequency => '말 거는 빈도';

  @override
  String get companionScreenQuiet => '조용함';

  @override
  String get companionScreenQuietHint => '드물게, 꼭 필요한 경우에만 말해요';

  @override
  String get companionScreenNormal => '보통';

  @override
  String get companionScreenNormalHint => '흥미로운 게 보이면 한마디 건네요';

  @override
  String get companionScreenChatty => '수다스러움';

  @override
  String get companionScreenChattyHint => '더 자주 말을 걸며 함께 수다 떨어요';

  @override
  String get companionScreenLive => '실시간';

  @override
  String get companionScreenLiveHint => '계속 함께 보며 1분에도 여러 번 말할 수 있어요. 비용이 가장 많이 들어요';

  @override
  String get companionScreenPerHour => '시간당 최대 말하기 횟수';

  @override
  String get companionScreenPerHourNone => '제한 없음';

  @override
  String companionScreenPerHourCount(int count) {
    return '$count마디';
  }

  @override
  String get companionScreenUsageAccess => '사용 중인 앱 알려 주기';

  @override
  String get companionScreenUsageAccessHint => '화면 녹화 방식에서는 어떤 앱을 사용 중인지 알기 위해 이 권한이 필요해요';

  @override
  String companionScreenCost(String amount) {
    return '오늘 약 ¥$amount 사용했어요';
  }

  @override
  String companionScreenCostAtLeast(String amount) {
    return '오늘 최소 ¥$amount 사용했어요';
  }

  @override
  String get companionNotices => '알림 살펴보기';

  @override
  String get companionNoticesHint => '선택한 앱에 알림이 오면 살펴보고 이야기할 만한 내용일 때만 말을 걸어요';

  @override
  String get companionNoticesNeedsAccess => '마지막 단계: DSH Go의 알림 읽기 권한을 허용해 주세요';

  @override
  String get companionNoticesAllow => '권한 허용';

  @override
  String get companionNoticesApps => '살펴볼 앱';

  @override
  String get companionNoticesAppsEmpty => '기능을 켠 뒤 알림이 온 앱이 여기에 표시돼요';

  @override
  String companionNoticesAppCount(int count) {
    return '최근 7일간 $count건';
  }

  @override
  String get companionNoticesQuiet => '최근에 온 알림이 없어요';

  @override
  String companionNoticesToday(int received, int said) {
    return '오늘 $received건 수신 · $said번 말을 걸었어요';
  }

  @override
  String get companionNoticesFooter =>
      '선택한 앱의 알림만 그녀의 모델로 전송해요. 원문은 저장하지 않으며 그녀가 남긴 짧은 근황(기억 페이지에서 삭제 가능)과 기기 내 건수, 사용량, 중복 방지 표시만 보관해요. 잠금 화면에서는 보지 않아요.';

  @override
  String get companionNoticesFailed => '변경하지 못했어요. 다시 시도해 주세요';

  @override
  String get companionNoticeLevelOff => '보지 않음';

  @override
  String get companionNoticeLevelOffHint => '이 앱의 알림은 읽지 않아요';

  @override
  String get companionNoticeLevelGlance => '잠깐 훑어보기';

  @override
  String get companionNoticeLevelGlanceHint => '알려 줄지 판단하는 데만 쓰고 보고 나면 바로 잊어요';

  @override
  String get companionNoticeLevelRemember => '기억하기';

  @override
  String get companionNoticeLevelRememberHint => '기억해 둘 만한 근황은 기록해 둬요';

  @override
  String get companionMemoryAll => '전체';

  @override
  String get companionMemoryFromNotices => '알림에서 알게 된 것';

  @override
  String get companionMemoryNoticesClear => '모두 지우기';

  @override
  String get companionMemoryNoticesClearTitle => '알림에서 본 기억을 모두 잊게 할까요?';

  @override
  String get companionMemoryNoticesClearBody => '알림을 통해 기록한 근황이 모두 삭제되며 같은 내용은 앞으로 다시 기록하지 않아요.';

  @override
  String get companionPanelCompany => '함께하기';

  @override
  String get companionPanelHer => '그녀';

  @override
  String get companionPanelTalk => '대화';

  @override
  String get companionPanelMore => '더 보기';

  @override
  String get companionDrawerHere => '항상 곁에';

  @override
  String get companionDrawerRoom => '컴패니언 하우스';

  @override
  String get companionTabRoom => '하우스';

  @override
  String get companionTabMemory => '기억';

  @override
  String get companionTabTasks => '부탁';

  @override
  String get companionTabHer => '그녀';

  @override
  String companionDrawerReminderToday(String time) {
    return '$time에 알림';
  }

  @override
  String companionDrawerReminderTomorrow(String time) {
    return '내일 $time';
  }

  @override
  String companionDrawerReminderLater(String date) {
    return '$date에 알림';
  }

  @override
  String companionRawEraseAsk(String quote) {
    return '\'$quote\' 원문도 함께 삭제할까요? 삭제하면 복구할 수 없어요.';
  }

  @override
  String companionRawEraseAskMany(String quote, int count) {
    return '\'$quote\' 외 원문 $count건도 함께 삭제할까요? 삭제하면 복구할 수 없어요.';
  }

  @override
  String get companionRawEraseYes => '삭제';

  @override
  String get companionRawEraseNo => '유지';

  @override
  String get companionRawErased => '네, 원문도 함께 삭제했어요.';

  @override
  String get companionRawKept => '네, 원문은 그대로 둘게요.';

  @override
  String get companionRawEraseGone => '이번에는 너무 늦어서 원문이 그대로 남았어요.';

  @override
  String get companionSetupWorkshop => '워크숍에서 찾아보기';

  @override
  String get companionRosterTitle => '컴패니언';

  @override
  String get companionRosterHere => '현재 하우스에 있음';

  @override
  String get companionRosterAdd => '컴패니언 추가';

  @override
  String get companionRosterBring => '하우스로 데려오기';

  @override
  String get companionRosterRemove => '이 기기에서 제거';

  @override
  String companionRosterRemoveConfirm(String name) {
    return '\'$name\' 컴패니언을 이 기기에서 제거할까요? 파일은 삭제되지만 기억과 알림은 그대로 남아요.';
  }

  @override
  String get companionMemoryPaused => '지금은 새 기억을 자동으로 저장할 수 없어요';

  @override
  String get companionMemoryPausedKey => '라이트 모드에서는 먼저 휴대폰에 모델 API 키를 입력해야 해요';

  @override
  String get companionMemoryPausedModel => '그녀의 세션에 아직 모델이 선택되지 않았어요';

  @override
  String get companionMemoryPausedTools => '이 모델은 기억 도구를 사용할 수 없어요. 다른 모델을 시도해 보세요';

  @override
  String get companionMemoryPausedHost => '호스트에 연결할 수 없어요. 다시 연결되면 다음 대화 때 이어서 기억해요';

  @override
  String get companionFloatSetup => '하우스에 들어가 준비를 마쳐 주세요';

  @override
  String get companionFloatNotReady => '아직 준비가 되지 않았어요. 하우스에서 확인해 주세요';

  @override
  String get companionFloatCheckTurn => '연결되지 않았어요. 하우스에서 이번 차례를 확인해 주세요';

  @override
  String get companionFloatFailed => '이번 차례가 끝나지 않았어요. 하우스에서 어디서 멈췄는지 확인해 주세요';

  @override
  String get companionScreenVisionFailed => '최근 몇 번 이미지 인식에 실패했어요. 실패한 차례는 텍스트로 대체하고 다음번에 다시 이미지를 시도해요';

  @override
  String get companionAppearanceTitle => '하우스 외관';

  @override
  String get companionAppearanceSubtitle => '테마 색상, 밝기 및 방 배경';

  @override
  String get companionAppearanceTheme => '테마 색상';

  @override
  String get companionAppearanceFollowApp => '앱 설정 따르기';

  @override
  String get companionAppearanceBrightness => '화면 밝기';

  @override
  String get companionAppearanceBackdrop => '방 배경';

  @override
  String get companionBackdropTheme => '분위기 그라데이션';

  @override
  String get companionBackdropWater => '바닷속 수경';

  @override
  String get companionBackdropScene => '엄선된 풍경';

  @override
  String get companionBackdropImage => '사용자 지정 이미지';

  @override
  String get companionSceneAurora => '극야의 오로라';

  @override
  String get companionSceneSunset => '따스한 노을 섬';

  @override
  String get companionSceneForest => '안개 낀 소나무 숲';

  @override
  String get companionSceneSakura => '벚꽃 달밤';

  @override
  String get companionBackdropPickImage => '이미지 선택';

  @override
  String get companionBackdropChangeImage => '이미지 변경';

  @override
  String get companionBackdropClearImage => '이미지 제거';

  @override
  String get companionBackdropBlur => '배경 흐림';

  @override
  String get companionBackdropDim => '배경 어둡게';

  @override
  String get companionBackdropImageFailed => '이 이미지를 불러올 수 없어요. 다른 파일을 시도해 보세요';

  @override
  String get companionAppearanceReset => '기본값 복원';

  @override
  String get companionSpeechPullHint => '아래로 당겨 대화 기록 보기';

  @override
  String get companionBindSessionTitle => '기존 세션 연결';

  @override
  String get companionBindSessionHint => '이 호스트에 남아 있는 이전 컴패니언 하우스 대화로 돌아가요';

  @override
  String get companionBindSessionSheetHint => '이 호스트에 있는 기존 컴패니언 하우스 대화(보관된 대화 포함)를 표시해요.';

  @override
  String get companionBindSessionDisconnected => '지금은 호스트에 연결되어 있지 않아요. 연결한 뒤 대화를 선택해 주세요.';

  @override
  String get companionBindSessionLoading => '컴패니언 하우스 세션을 찾는 중…';

  @override
  String get companionBindSessionEmpty => '이 호스트에 연결할 수 있는 다른 컴패니언 하우스 세션이 없어요.';

  @override
  String get companionBindSessionLoadFailed => '지금은 호스트의 세션 목록을 불러올 수 없어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get companionBindSessionCurrent => '현재 연결됨';

  @override
  String get companionBindSessionArchived => '보관됨';

  @override
  String get companionBindSessionConfirmTitle => '이 대화를 연결할까요?';

  @override
  String companionBindSessionConfirmBody(String title) {
    return '하우스가 \'$title\' 대화로 전환되며 현재 대화는 호스트에 보관돼요. 이전에 잊어 달라고 한 내용이 있더라도 이전 대화에 적혀 있던 기록은 그대로 남아요.';
  }

  @override
  String get companionBindSessionConfirmAction => '연결';

  @override
  String get companionBindSessionDone => '이 대화로 돌아왔어요.';

  @override
  String get companionBindSessionUnsupported => '이 호스트 엔진 버전이 오래되어 기존 세션을 연결할 수 없어요. 먼저 호스트를 업데이트해 주세요.';

  @override
  String get companionBindSessionInUse => '이 대화는 이미 다른 컴패니언에 연결되어 있어요.';

  @override
  String get companionBindSessionFailed => '연결하지 못했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String companionHiveLineDecide(String room, String question) {
    return '\'$room\' 방에서 결정을 기다리고 있어요: $question';
  }

  @override
  String companionHiveLineChoose(String room, String question, String options) {
    return '\'$room\' 방에서 결정을 기다리고 있어요: $question ($options)';
  }

  @override
  String companionHiveLineAllow(String room, String agent) {
    return '\'$room\' 방에서 $agent 에이전트가 승인을 기다리며 멈춰 있어요. 확인해 볼까요?';
  }

  @override
  String companionHiveLineTrouble(String room, String agent, String reason) {
    return '\'$room\' 방에서 $agent 에이전트가 작업을 계속할 수 없어요: $reason';
  }

  @override
  String companionHiveLineStuck(String room, String task) {
    return '\'$room\' 방이 \'$task\' 단계에서 멈춰 있어요. 제가 한번 재촉해 볼까요?';
  }

  @override
  String companionHiveLinePaused(String room) {
    return '\'$room\' 방에서 대화가 여러 번 오가다 잠시 멈췄어요. 계속 진행할까요?';
  }

  @override
  String companionHiveLineDone(String room, String result) {
    return '\'$room\' 방 작업이 끝났어요: $result';
  }

  @override
  String companionHiveLineDonePlain(String room) {
    return '\'$room\' 방 작업이 끝났어요. 확인해 볼까요?';
  }

  @override
  String companionHiveAway(String device) {
    return '$device 연결되지 않음';
  }

  @override
  String companionHiveCard(String room, String status) {
    return '\'$room\' 방, $status';
  }

  @override
  String get companionHiveHelpers => '기본으로 도움 요청할 에이전트';

  @override
  String get companionHiveHelpersAbout => '대상을 따로 지정하지 않고 에이전트에게 일을 맡길 때 이 에이전트들에게 도움을 요청해요.';

  @override
  String get companionHiveHelpersAll => '로그인된 모든 에이전트';

  @override
  String get companionHiveHelpersAllAbout => '현재 사용 중인 기기 기준';

  @override
  String companionHiveHelpersCount(int count) {
    return '$count명';
  }

  @override
  String get companionHiveHelpersNotHere => '이 기기에 없음';

  @override
  String get companionHiveHelpersNobody => '에이전트가 있는 기기를 연결하면 여기서 선택할 수 있어요.';

  @override
  String get computerThisComputer => '이 컴퓨터';

  @override
  String computerErrUnknown(String name) {
    return '\'$name\'에서 이 기기를 더 이상 인식하지 못해요. 컴퓨터에서 제거되었을 수 있어요. QR 코드를 다시 스캔해 페어링해 주세요.';
  }

  @override
  String computerErrVersion(String name) {
    return '\'$name\'의 버전이 이 앱과 호환되지 않아요. 양쪽 모두 최신 버전으로 업데이트해 주세요.';
  }

  @override
  String computerErrUnreachable(String name) {
    return '\'$name\'에 연결할 수 없어요. 전원이 켜져 있고 이 기기와 같은 네트워크에 있는지 확인해 주세요.';
  }

  @override
  String get computerNoDshTitle => '이 컴퓨터에 DSH가 없어요. 다른 에이전트와 하이브는 정상적으로 쓸 수 있지만 채팅과 파일은 DSH가 필요해요.';

  @override
  String get computerDshIdleTitle => 'DSH가 아직 시작되지 않았어요. 다른 에이전트와 하이브는 정상적으로 쓸 수 있지만 채팅과 파일은 먼저 시작해야 해요.';

  @override
  String get computerNoChatsYet => 'DSH를 시작하면 채팅이 여기에 표시돼요';

  @override
  String get computerStartDsh => 'DSH 시작';

  @override
  String get computerInstallDsh => 'DSH 설치';

  @override
  String computerDshFailed(String error) {
    return 'DSH를 시작하지 못했어요: $error';
  }

  @override
  String get computerSectionTitle => '컴퓨터';

  @override
  String get computerSectionFooter => '데스크톱용 DSH Go가 설치된 컴퓨터는 표시되는 페어링 QR 코드를 스캔하면 돼요. 계정이나 SSH는 필요하지 않아요.';

  @override
  String get computerPairEntry => 'QR 스캔으로 컴퓨터 연결';

  @override
  String get computerPairSubtitle => '컴퓨터의 DSH Go에 표시된 QR 코드를 스캔하거나 페어링 링크를 붙여넣으세요';

  @override
  String get computerPairAddress => '주소';

  @override
  String get computerPairHint => '본인의 컴퓨터만 페어링하세요. 이 링크로 이 기기가 해당 컴퓨터의 모든 에이전트에 접근할 수 있어요.';

  @override
  String get computerPairErrNotLink => '컴퓨터 페어링 링크가 아니에요.';

  @override
  String get computerPairErrExpired => '페어링 코드가 만료되었거나 이미 사용되었어요. 컴퓨터에서 새로 생성해 주세요.';

  @override
  String get computerPairErrUnreachable => '이 컴퓨터에 연결할 수 없어요. 전원이 켜져 있고 이 기기와 같은 네트워크에 있는지 확인해 주세요.';

  @override
  String get computerPairErrRefused => '컴퓨터가 페어링을 거부했어요(버전이 호환되지 않거나 알 수 없는 코드예요).';

  @override
  String computerRemoveTitle(String name) {
    return '\'$name\' 제거할까요?';
  }

  @override
  String get computerRemoveBody => '제거하면 이 기기에서 더 이상 연결하지 않아요. 다시 연결하려면 재페어링해야 해요. 컴퓨터 쪽 기록은 자동으로 삭제되지 않아요.';

  @override
  String get computerRemove => '제거';

  @override
  String get computerRename => '이름';

  @override
  String get computerScanConnectSubtitle => '데스크톱 페어링 코드와 DSH Remote QR 코드를 자동으로 인식해요';

  @override
  String computerErrRelayAuth(String name) {
    return '$name의 릴레이 액세스 토큰이 유효하지 않거나 누락되었어요. 토큰을 확인하고 다시 페어링해 주세요.';
  }

  @override
  String computerErrRelayBusy(String name) {
    return '$name의 릴레이가 혼잡해요. 잠시 후 다시 시도해 주세요.';
  }

  @override
  String get computerPairRelay => '릴레이';

  @override
  String get computerPairRelayTokenTitle => '릴레이 액세스 토큰 필요';

  @override
  String get computerPairRelayTokenBody => '이 자체 호스팅 릴레이는 액세스 토큰이 필요해요. 페어링을 계속하려면 입력하세요. 토큰은 이 기기의 보안 저장소에만 저장돼요.';

  @override
  String get computerPairRelayTokenHint => '릴레이 액세스 토큰 입력';

  @override
  String get computerPairRelayTokenSubmit => '페어링 계속';

  @override
  String get computerPairErrRelayAuthInvalid => '릴레이 액세스 토큰이 올바르지 않아요. 확인 후 다시 시도해 주세요.';

  @override
  String get computerPairErrRelayBusy => '릴레이 연결 수가 한도에 도달했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get computerPairErrRelayUnreachable => '이 컴퓨터에 연결할 수 없어요. 온라인 상태이고 릴레이 서비스에 연결 가능한지 확인해 주세요.';

  @override
  String get computerRelayUrlLabel => '자체 릴레이 URL (선택)';

  @override
  String get computerRelayUrlHelp => '비워 두면 LAN만 사용해요 — 로그인 불필요, DSH Remote와 무관해요';

  @override
  String get computerRelayTokenLabel => '릴레이 액세스 토큰 (선택)';

  @override
  String get computerScopeLanOnly => 'LAN 전용';

  @override
  String get computerScopeCrossNetwork => '원격 지원';

  @override
  String get computerScopeRelay => '자체 릴레이';

  @override
  String get computerPairScope => '연결 범위';

  @override
  String get computerPairLanOnlyHint =>
      '이 QR 코드는 같은 LAN에서만 연결됩니다. 모바일 네트워크 등 외부에서 접속하려면 PC의 ‘기기’에서 자체 릴레이(로그인 불필요)를 켜거나 DSH Remote에 로그인하세요.';

  @override
  String get computerPairRelayCrossNetHint => '같은 LAN에서는 직접 연결되고, 외부 네트워크에서는 암호화된 자체 릴레이로 자동 전환됩니다.';

  @override
  String get computerSectionLanOnlyFooter =>
      '‘LAN 전용’ 컴퓨터는 휴대폰과 같은 Wi-Fi가 필요합니다. 외부에서 접속하려면 PC의 ‘기기’에서 자체 릴레이(로그인 불필요)나 DSH Remote를 켜거나 오른쪽 설정에서 릴레이 주소를 입력하세요.';

  @override
  String computerPairedLanOnlyNotice(String name) {
    return '‘$name’ 연결됨(LAN 전용) · 외부 접속은 PC에서 자체 릴레이 또는 DSH Remote를 켜세요';
  }

  @override
  String get desktopChats => '채팅';

  @override
  String get desktopDevices => '기기';

  @override
  String get desktopAgents => '에이전트';

  @override
  String get desktopFoldSidebar => '사이드바 접기';

  @override
  String get desktopUnfoldSidebar => '사이드바 펼치기';

  @override
  String get desktopResizeSidebar => '드래그하여 사이드바 너비 조절';

  @override
  String get desktopMinimize => '최소화';

  @override
  String get desktopMaximize => '최대화';

  @override
  String get desktopRestore => '복원';

  @override
  String get desktopClose => '닫기';

  @override
  String get desktopRecent => '최근';

  @override
  String get desktopThisComputer => '이 컴퓨터';

  @override
  String get desktopStarting => '시작하는 중';

  @override
  String get desktopFailed => '실행되지 않음';

  @override
  String get desktopFailedText => '이 컴퓨터의 호스트를 시작하지 못했어요';

  @override
  String desktopDevicesOnline(int count) {
    return '온라인 기기 $count대';
  }

  @override
  String get desktopNoDeviceOnline => '온라인 기기 없음';

  @override
  String get desktopShortcuts => '단축키';

  @override
  String get desktopKeySearch => '채팅 검색';

  @override
  String get desktopKeyNewChat => '새 채팅';

  @override
  String get desktopKeySections => '채팅, 하이브, 기기, 에이전트 전환';

  @override
  String get desktopKeySidebar => '사이드바 접기/펼치기';

  @override
  String get desktopKeySettings => '설정';

  @override
  String get desktopKeyBack => '뒤로';

  @override
  String get desktopKeySend => '보내기';

  @override
  String get desktopKeyNewLine => '줄바꿈';

  @override
  String get desktopKeyHelp => '단축키';

  @override
  String get desktopRenameComputer => '이 컴퓨터 이름 변경';

  @override
  String get desktopComputerName => '컴퓨터 이름';

  @override
  String get desktopPairTitle => '휴대폰 연결';

  @override
  String get desktopPairHint => '모바일 DSH Go로 QR 코드를 스캔하세요';

  @override
  String desktopPairExpires(String time) {
    return '$time 후 만료';
  }

  @override
  String get desktopPairExpired => '만료됨';

  @override
  String get desktopPairRenew => '새 코드';

  @override
  String get desktopPairCopy => '링크 복사';

  @override
  String get desktopPaired => '연결됨';

  @override
  String get desktopPairAnother => '기기 추가 연결';

  @override
  String get desktopDevicesKnown => '연결된 기기';

  @override
  String get desktopDevicesKnownHint => '이 컴퓨터의 에이전트에 접근할 수 있어요';

  @override
  String get desktopDevicesNone => '연결된 기기가 아직 없어요';

  @override
  String get desktopDevicesNoneHint => '왼쪽 코드를 스캔하면 휴대폰이 연결돼요';

  @override
  String get desktopOnline => '온라인';

  @override
  String get desktopAway => '오프라인';

  @override
  String desktopAwaySince(String ago) {
    return '오프라인 · $ago';
  }

  @override
  String get desktopPathLan => '로컬 네트워크';

  @override
  String get desktopPathP2p => '직접 연결';

  @override
  String get desktopPathRelay => '릴레이';

  @override
  String get desktopRemove => '제거';

  @override
  String desktopRemoveAsk(String name) {
    return '\'$name\' 제거할까요?';
  }

  @override
  String get desktopRemoveText => '즉시 연결이 끊기며, 다시 연결하려면 QR 코드를 다시 스캔해야 해요';

  @override
  String get desktopJoin => '다른 컴퓨터 참여';

  @override
  String get desktopJoinHint => '해당 컴퓨터의 페어링 링크를 붙여넣으세요';

  @override
  String get desktopJoinAction => '참여';

  @override
  String get desktopJoinFailed => '참여하지 못했어요. 링크가 만료되었을 수 있어요';

  @override
  String get desktopHiveRooms => '방';

  @override
  String get desktopHiveActivity => '활동';

  @override
  String get desktopDshRunning => '실행 중';

  @override
  String get desktopDshFound => '감지됨';

  @override
  String get desktopNeedsPart => '실행 구성 요소가 하나 필요해요';

  @override
  String get desktopWelcome => 'DSH Go에 오신 것을 환영해요';

  @override
  String get desktopWelcomeText => '먼저 이 컴퓨터에 있는 구성을 확인한 뒤 휴대폰을 연결해 보세요';

  @override
  String get desktopStepComputer => '이 컴퓨터';

  @override
  String get desktopStepPhone => '휴대폰';

  @override
  String get desktopStepStart => '시작';

  @override
  String get desktopScanTitle => '이 컴퓨터의 에이전트';

  @override
  String get desktopScanText => '감지된 에이전트는 바로 사용할 수 있고 휴대폰과도 함께 작업할 수 있어요';

  @override
  String get desktopScanLooking => '확인하는 중…';

  @override
  String get desktopCanInstall => '설치 가능';

  @override
  String get desktopSignIn => '로그인';

  @override
  String get desktopNext => '다음';

  @override
  String get desktopSkip => '건너뛰기';

  @override
  String get desktopStart => '시작';

  @override
  String get desktopPhoneTitle => '휴대폰 연결';

  @override
  String get desktopReadyTitle => '준비 완료';

  @override
  String get desktopReadyText => '나중에 \'기기\'에서 휴대폰을 연결할 수 있어요';

  @override
  String desktopReadyAgents(int count) {
    return '사용 가능한 에이전트 $count개';
  }

  @override
  String desktopReadyPhone(String name) {
    return '\'$name\' 연결됨';
  }

  @override
  String get desktopTipSteer => '생성 중에 보내기 버튼을 우클릭하면 방향 전환, 대기열 추가 또는 중단을 할 수 있어요';

  @override
  String get desktopTipReplyMenu => 'AI 답변을 우클릭하면 복사, 인용 또는 재생성을 할 수 있어요';

  @override
  String get desktopTipEditResend => '보낸 메시지를 우클릭하면 기존 대화를 유지한 채 수정해서 다시 보낼 수 있어요';

  @override
  String get desktopTipDrawerMenu => '사이드바의 채팅을 우클릭하면 고정, 이름 변경 또는 보관을 할 수 있어요';

  @override
  String get desktopTipCopyPath => '변경 카드에서 파일을 우클릭하면 경로를 복사할 수 있어요';

  @override
  String get desktopTipShortcuts => 'Enter로 전송, Shift+Enter로 줄바꿈, Ctrl+/로 전체 단축키를 볼 수 있어요';

  @override
  String get desktopTipSearch => 'Ctrl+K로 채팅을 검색하고 방향키와 Enter로 바로 열 수 있어요';

  @override
  String get desktopAgentRunningHintBusy => '생성 중 · 보내기 우클릭으로 중단';

  @override
  String get desktopActivityTipSpeed => '캡슐 우클릭으로 실시간 출력 속도 보기';

  @override
  String get desktopActivityTipSendModes => '보내기 우클릭으로 대기열/중단 선택';

  @override
  String get desktopActivityTipFork => '답변 우클릭으로 분기/재생성';

  @override
  String get desktopActivityTipEditResend => '보낸 메시지 우클릭으로 수정 후 재전송';

  @override
  String get desktopActivityTipSearch => 'Ctrl+K로 이전 채팅 빠르게 검색';

  @override
  String get desktopActivityTipShortcuts => 'Ctrl+/로 전체 단축키 보기';

  @override
  String get desktopFirewallMissingTitle => '로컬 네트워크 액세스 허용';

  @override
  String get desktopFirewallMissingBody =>
      '같은 Wi-Fi의 휴대폰이 이 컴퓨터를 찾으려면 Windows에서 DSH Go 호스트의 개인 네트워크 액세스를 허용해야 해요. 한 번만 확인해 주세요.';

  @override
  String get desktopFirewallMissingAction => '방화벽에서 허용';

  @override
  String get desktopFirewallBlockedTitle => 'Windows 방화벽에서 연결 차단 중';

  @override
  String get desktopFirewallBlockedBody =>
      'Windows 방화벽 차단 규칙 때문에 같은 Wi-Fi의 휴대폰이 이 컴퓨터를 찾지 못하고 있어요. 확인하면 개인 네트워크 허용 규칙으로 자동 교체돼요.';

  @override
  String get desktopFirewallBlockedAction => '방화벽 규칙 복구';

  @override
  String get desktopFirewallAllowing => '확인 대기 중…';

  @override
  String get desktopFirewallCancelled => '확인이 취소되었어요. 이 컴퓨터는 정상적으로 사용할 수 있지만 휴대폰은 아직 연결할 수 없어요. 언제든 다시 시도할 수 있어요.';

  @override
  String get desktopFirewallFailed => '방화벽 규칙을 추가하지 못했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get desktopCloseToTray => '창을 닫을 때 트레이로 최소화';

  @override
  String get desktopCloseToTrayHint => '호스트가 백그라운드에서 계속 실행되며 트레이에서 언제든 다시 열 수 있어요. 끄면 창을 닫을 때 바로 종료돼요.';

  @override
  String get desktopFeelSoundsHint => '전송, 답변 완료/중단, 승인 대기, 질문, 오류 및 모드 전환 시 알림음을 재생해요';

  @override
  String get desktopEnterSends => 'Enter로 보내기';

  @override
  String get desktopEnterSendsHint => '켜면 Enter로 전송하고 Shift+Enter로 줄을 바꿔요. 끄면 Ctrl/⌘+Enter로 전송해요.';

  @override
  String get desktopSoundsSection => '소리';

  @override
  String get desktopKeyPasteAttachment => '이미지 또는 파일 붙여넣기';

  @override
  String get desktopDropTitle => '놓아서 첨부하기';

  @override
  String desktopDropTitleCount(int count) {
    return '놓아서 $count개 첨부하기';
  }

  @override
  String get desktopDropHint => '이미지 및 파일 지원';

  @override
  String get desktopDropImagesOnlyHint => '여기서는 이미지만 첨부할 수 있어요';

  @override
  String get desktopFoldersNotSupported => '폴더는 직접 첨부할 수 없어요';

  @override
  String get desktopStepPrefs => '환경 설정';

  @override
  String get desktopBack => '이전';

  @override
  String get desktopAutoStart => '로그인 시 자동 시작';

  @override
  String get desktopAutoStartHint => 'Windows 로그인 시 트레이로 최소화해 실행하여 호스트를 항상 준비합니다';

  @override
  String get desktopReopenWizard => '설치 마법사 다시 열기';

  @override
  String get desktopReopenWizardHint => '로컬 Agent, 데스크톱 설정, 휴대폰 페어링 및 방화벽을 다시 확인합니다';

  @override
  String get desktopPrefsTitle => '작업 방식에 맞게 데스크톱 설정';

  @override
  String get desktopPrefsText => '테마와 백그라운드 동작을 바로 미리 볼 수 있으며, 설정에서 언제든 바꿀 수 있습니다.';

  @override
  String get desktopPrefsAutoUpdate => '데스크톱 업데이트 자동 확인';

  @override
  String get desktopPrefsAutoUpdateHint => '매일 새 버전을 조용히 확인하고 앱 안에서 원클릭 업데이트를 지원합니다';

  @override
  String desktopScanSummaryReady(int count) {
    return '$count개 준비됨';
  }

  @override
  String desktopScanSummaryInstallable(int count) {
    return '$count개 설치 가능';
  }

  @override
  String desktopScanSummarySignIn(int count) {
    return '$count개 로그인 필요';
  }

  @override
  String get desktopPhoneStepsTitle => '3단계로 페어링';

  @override
  String get desktopPhoneStep1 => '휴대폰에서 DSH Go를 열고 \'기기\' 탭으로 이동하세요';

  @override
  String get desktopPhoneStep2 => '스캔을 눌러 왼쪽 QR 코드를 비추세요';

  @override
  String get desktopPhoneStep3 => '같은 LAN에서는 바로 연결되며, 외부 접속은 ‘기기’에서 자체 릴레이나 DSH Remote를 켜면 됩니다';

  @override
  String get desktopFirewallAllowed => 'LAN 인바운드 규칙이 허용되었습니다';

  @override
  String get desktopReadyCardAgents => '로컬 Agent';

  @override
  String get desktopReadyCardAgentsNone => 'Agent 화면에서 언제든 설치';

  @override
  String get desktopReadyCardDesktop => '데스크톱 설정';

  @override
  String get desktopReadyCardPhone => '휴대폰 페어링';

  @override
  String get desktopReadyCardPhoneLater => '기기 화면에서 나중에 스캔';

  @override
  String desktopUpdateAvailablePill(String version) {
    return '새 버전 $version 사용 가능';
  }

  @override
  String desktopUpdateReadyPill(String version) {
    return '새 버전 $version 준비됨';
  }

  @override
  String get desktopCrossNetworkSection => '네트워크 간 연결';

  @override
  String get desktopRelayTitle => '자체 호스팅 릴레이';

  @override
  String get desktopRelayNoLoginBadge => '로그인 불필요';

  @override
  String get desktopRelayHint => '계정 없이 자체 릴레이 URL만 입력하면 다른 네트워크에서도 암호화 연결돼요';

  @override
  String get desktopRelayDeployNote => 'Docker 또는 Cloudflare Workers로 단독 배포할 수 있으며 DSH Remote에 의존하지 않아요';

  @override
  String get desktopRelayStatusOff => '꺼짐';

  @override
  String get desktopRelayStatusStandby => '대기 중';

  @override
  String get desktopRelayStatusConnecting => '연결 중…';

  @override
  String get desktopRelayStatusConnected => '연결됨';

  @override
  String get desktopRelayStatusError => '오류';

  @override
  String get desktopRelayConfigure => '설정';

  @override
  String get desktopRelayUrlLabel => '릴레이 URL';

  @override
  String get desktopRelayUrlHint => 'https://relay.example.com';

  @override
  String get desktopRelayInvalidUrl => '올바른 https:// 릴레이 URL을 입력하세요 (http://는 로컬/사설 네트워크에서만 허용)';

  @override
  String get desktopRelayTokenLabel => '액세스 토큰 (선택)';

  @override
  String get desktopRelayTokenHint => '릴레이에서 RELAY_TOKEN이 필요한 경우에만 입력';

  @override
  String get desktopRelayTokenKeepHint => '설정됨 — 비워 두면 유지됩니다';

  @override
  String get desktopRelayTokenConfigured => '토큰 설정됨';

  @override
  String get desktopRelayTokenClear => '토큰 지우기';

  @override
  String get desktopRelayTokenWillClear => '저장 시 설정된 토큰이 삭제됩니다';

  @override
  String get desktopRelaySaveFailed => '릴레이 설정을 저장하지 못했어요. 다시 시도해 주세요.';

  @override
  String get desktopJoinRelayTokenBody => '이 링크의 릴레이에는 액세스 토큰이 필요해요. 계속 참여하려면 입력하세요.';

  @override
  String get desktopJoinRelayAuthFailed => '릴레이 액세스 토큰이 거부되어 참여하지 못했어요';

  @override
  String get desktopRemoteAccountTitle => 'DSH Remote';

  @override
  String get desktopRemoteOptionalBadge => '선택';

  @override
  String get desktopRemoteAccountHint => '같은 계정으로 여러 컴퓨터에 다른 네트워크에서 연결하고 자체 서버도 지원해요';

  @override
  String get desktopRemoteHostOnline => '호스트 온라인';

  @override
  String get desktopRemoteHostOnlyBadge => '페어링 호스트 모드';

  @override
  String get desktopRemoteHostOnlyHint => '모바일 QR 페어링으로 온라인 상태예요. 다른 호스트 하이브에 참여하려면 계정으로 로그인하세요.';

  @override
  String get desktopRemoteServerLabel => '서버 URL';

  @override
  String get desktopRemoteServerApply => '적용';

  @override
  String get desktopRemoteInvalidServer => '올바른 https:// 서버 URL을 입력하세요 (http://는 로컬/사설 네트워크에서만 허용)';

  @override
  String get desktopRemoteOAuthWaiting => '브라우저에서 로그인을 완료해 주세요…';

  @override
  String get desktopRemotePairStart => '모바일 QR로 페어링';

  @override
  String get desktopRemotePairQrHint => '모바일 DSH Go로 스캔한 뒤 휴대폰에 표시된 8자리 코드를 입력하세요';

  @override
  String desktopRemotePairClaimedBy(String name) {
    return '‘$name’에서 스캔함';
  }

  @override
  String get desktopRemotePairCodeHint => '8자리 코드 입력';

  @override
  String get desktopRemotePairConfirm => '페어링 확인';

  @override
  String get desktopRemotePasswordLogin => '이메일 및 비밀번호';

  @override
  String get desktopRemote2faHint => '2단계 인증 코드를 입력하세요';

  @override
  String get desktopRemote2faSubmit => '인증 후 로그인';

  @override
  String get desktopRemoteSiblingHosts => '같은 계정의 다른 호스트';

  @override
  String get desktopRemoteNoSiblingHosts => '아직 다른 호스트가 없어요. 새로고침해서 확인하세요';

  @override
  String get desktopRemoteJoinHive => '하이브 합류';

  @override
  String get desktopRemoteDisconnectHive => '연결 해제';

  @override
  String get desktopRemoteInHive => '하이브 연결됨';

  @override
  String get desktopRemoteActionFailed => '작업을 완료하지 못했어요. 다시 시도해 주세요.';

  @override
  String get desktopRemoteCollapse => '접기';

  @override
  String get desktopSshTitle => 'SSH 호스트';

  @override
  String get desktopSshHint => '직접 서버에 연결해요 — 릴레이 없이, DSH를 설치하지 않아도 돼요';

  @override
  String get desktopSshLeaveHive => '하이브 제외';

  @override
  String get desktopSshHiveEnabled => '하이브 켜짐';

  @override
  String get desktopSshHiveUnverified => '지문 미확인';

  @override
  String get desktopPairScopeLanOnly => 'LAN 전용 QR · 오른쪽에서 자체 릴레이 또는 DSH Remote를 켜면 원격 연결 가능';

  @override
  String get desktopPairScopeRelay => '자체 릴레이 포함 · 원격 연결 지원';

  @override
  String get desktopPairScopeLanWithRemote => 'LAN QR · DSH Remote로 원격 연결 활성화됨';

  @override
  String get desktopWindowTrayHardwareRender => '하드웨어 렌더링으로 복원 후 다시 시작';

  @override
  String get desktopWindowTrayOpen => '열기';

  @override
  String get desktopWindowTrayPair => '휴대폰 페어링';

  @override
  String get desktopWindowTrayQuit => '종료';

  @override
  String get desktopWindowTraySoftwareRender => '소프트웨어 렌더링으로 다시 시작';

  @override
  String get desktopWindowTrayTip => 'DSH Go';

  @override
  String get desktopWindowTrayCheckUpdate => '업데이트 확인';

  @override
  String get automaticDiagnosticsRecover => '로컬 기록 복구';

  @override
  String get automaticDiagnosticsRecoverHint => '이 기기에 이미 있는 분석 기록만 복구하며 이전 오류는 건너뛰고 요청을 다시 보내지 않아요.';

  @override
  String get automaticDiagnosticsTitle => '자동 장애 분석';

  @override
  String get automaticDiagnosticsHint =>
      '기본적으로 꺼져 있어요. 로컬 포그라운드에서 엔진이 준비된 경우에만 전송하며, 같은 유형의 오류는 24시간 동안 합쳐요. 끄면 새 요청만 멈추고 이미 전송된 내용은 회수할 수 없어요.';

  @override
  String get automaticDiagnosticsConsentTitle => '자동 장애 분석을 켤까요?';

  @override
  String get automaticDiagnosticsConsent =>
      '오류가 생기면 앱이 민감 정보를 제거한 버전, 기기, 런타임 상태, 오류 유형, 음성 단계, 종료 원인을 현재 모델 제공업체로 보내 분석해요(모델 요금이 발생할 수 있음). 채팅, 녹음, 자격 증명, 원본 로그는 절대 포함되지 않아요.\n\n보고서는 별도의 읽기 전용 채팅으로 열리며 현재 대화를 방해하거나 자동 수정하거나 GitHub에 올리지 않아요. 끄거나 호스트를 전환하면 새 분석이 멈추지만 이미 전송된 데이터는 회수할 수 없어요.';

  @override
  String get automaticDiagnosticsEnable => '동의하고 켜기';

  @override
  String get automaticDiagnosticsOff => '꺼짐';

  @override
  String get automaticDiagnosticsWaiting => '로컬 엔진 준비 대기 중(포그라운드 필요)';

  @override
  String get automaticDiagnosticsReady => '켜짐 · 새 오류 대기 중';

  @override
  String get automaticDiagnosticsCollecting => '오류 정보 정리 중';

  @override
  String get automaticDiagnosticsAnalyzing => '별도 채팅에서 분석 중(최대 2분)';

  @override
  String get automaticDiagnosticsComplete => '분석 완료';

  @override
  String get automaticDiagnosticsCancelled => '분석이 중단되었어요(자동 재시도 없음)';

  @override
  String get automaticDiagnosticsFailed => '분석에 실패했어요(자동 재시도 없음)';

  @override
  String get automaticDiagnosticsStoreFailed => '진단 설정을 저장하지 못해 자동 분석이 일시 중지되었어요';

  @override
  String get automaticDiagnosticsCancelFailed => '중지하지 못했어요. 보고서 채팅을 열어 직접 중지해 주세요';

  @override
  String get automaticDiagnosticsViewReport => '최신 분석 채팅 보기';

  @override
  String get automaticDiagnosticsReportHint => '눌러서 확인하세요. 현재 채팅을 방해하지 않아요(보고서가 아직 생성 중일 수 있음).';

  @override
  String get automaticDiagnosticsReportTitle => '자동 장애 분석 보고서';

  @override
  String get systemImeTitle => '시스템 입력기(IME) 진단';

  @override
  String get systemImeOhosTitle => '이 앱의 키보드 레이아웃';

  @override
  String get systemImeOhosCollect => '최근 키보드 레이아웃 내보내기';

  @override
  String get systemImeOhosPrivacy =>
      '문제를 재현한 뒤 눌러 주세요. 최근 120초 동안의 메인 창 키보드 표시 여부, 높이, 여백 기록만 최대 64건 수집하며 입력한 글자나 시스템 입력기 로그는 포함되지 않아요.';

  @override
  String get systemImeOhosUnavailable => '메인 창을 사용할 수 없어요. 채팅 화면으로 돌아가 다시 시도해 주세요';

  @override
  String get systemImeCollect => '이번 로그 수집';

  @override
  String get systemImePrivacy =>
      '문제를 재현한 뒤 수집해 주세요. 매번 시스템 확인이 필요해요. 최근 120초의 고정 이벤트만 최대 64건 읽으며 입력한 내용이나 원본 로그는 포함하지 않고 권한도 자동으로 요청하지 않아요.';

  @override
  String get systemImeEvidenceLimits => '참고: 키보드 열기/닫기 요청이 실제 표시를 보장하지 않으며, 결과가 비어 있거나 수집에 실패해도 시스템에 문제가 없다는 뜻은 아니에요.';

  @override
  String get systemImeNotCollected => '아직 수집하지 않음';

  @override
  String get systemImeCollecting => '확인 또는 수집 완료 대기 중…';

  @override
  String get systemImeRetained => '이번 증거 보관됨';

  @override
  String get systemImeNoEvents => '일치하는 이벤트를 찾지 못했어요';

  @override
  String get systemImeUnavailable => '사용 가능한 권한 채널이 선택되지 않았어요';

  @override
  String get systemImeUnsupported => '현재 버전이나 채널에서는 수집을 지원하지 않아요';

  @override
  String get systemImeDenied => '이번 수집이 승인되지 않았어요';

  @override
  String get systemImeCancelled => '이번 수집을 취소했어요';

  @override
  String get systemImeBusy => '채널이 사용 중이에요. 잠시 후 다시 시도해 주세요';

  @override
  String get systemImeTimeout => '수집 시간이 초과되었어요. 다시 시도해 주세요';

  @override
  String get systemImeLimitExceeded => '수집 한도를 초과해 이벤트를 보관하지 않았어요';

  @override
  String get systemImeFailed => '수집에 실패했거나 응답이 올바르지 않아요';

  @override
  String get systemImeEventCount => '보관된 이벤트 수';

  @override
  String get systemImeCapturedAt => '수집 시각';

  @override
  String get systemImePermissions => '휴대폰 제어 권한 설정 (선택)';

  @override
  String get systemImePermissionsHint => '필요할 때만 권한 채널을 설정하면 되며 진단 때문에 따로 켤 필요는 없어요. 기존 권한이 있어도 이번 수집이 자동 승인되지는 않아요.';

  @override
  String get systemImeClear => '증거 지우기 및 수집 취소';

  @override
  String get systemImeMemory =>
      '증거는 메모리에만 보관되어 앱을 재시작하면 사라지며, 새로 수집하면 이전 기록을 덮어써요. 직접 \'AI에게 진단 요청\'하거나 ZIP을 내보낼 때만 포함되며, 지워도 이미 내보낸 파일은 유지돼요.';

  @override
  String get engineNewChatDefaultsLast => '새 채팅 기본값 (마지막 선택)';

  @override
  String get engineNewChatDefaultsFixed => '새 채팅 기본값 (고정)';

  @override
  String get engineNewChatUseLast => '마지막 선택 유지';

  @override
  String get engineNewChatUseFixed => '고정 기본값';

  @override
  String get engineNewChatDefaultsHint =>
      '현재 호스트에 저장되며 새 채팅의 모델과 추론 깊이만 영향을 받아요.\n\n권한은 별도의 기본값을 유지하며 임시 세션 승인을 이어받지 않아요.';

  @override
  String get engineNewChatDefaultsLegacy => '이 엔진은 마지막 선택 유지 방식만 지원해 고정 기본값을 쓸 수 없고 전환 시 저장 여부도 확인할 수 없어요.';

  @override
  String get engineNewChatDefaultsUnsupported => '이 호스트에는 편집할 수 있는 기본 모델 설정이 없어요';

  @override
  String get engineNewChatDefaultsSelectionUnavailable => '이 모델이나 추론 깊이는 더 이상 사용할 수 없어요. 다시 선택해 주세요.';

  @override
  String get engineNewChatDefaultsInheritedEffort =>
      '호스트 기본 구성에 추론 깊이가 고정되어 있어 추론 미지원 모델용으로 지울 수 없어요. 먼저 호스트 구성을 수정해 주세요.';

  @override
  String get engineNewChatDefaultsSaving => '기본값을 저장하고 확인하는 중…';

  @override
  String get engineNewChatDefaultsUnconfirmed =>
      '모든 기본값을 확인하지 못했어요(호스트 구성이나 다른 클라이언트가 변경했을 수 있음). 새로고침해 모델과 추론 깊이를 확인해 주세요.';

  @override
  String get engineModelDefaultSaveFailed => '이 채팅의 모델은 전환했지만 새 채팅 기본값은 저장하지 못했어요. \'설정 › 모델\'에서 다시 시도해 주세요.';

  @override
  String get engineAccountSignedIn => 'DeepSeek 계정에 로그인됨';

  @override
  String get engineAccountSignOutTitle => 'DeepSeek 계정에서 로그아웃할까요?';

  @override
  String get engineAccountSignOutBusy => '로그아웃하면 계정 모델을 사용 중인 작업이 즉시 중단돼요. 채팅과 파일은 그대로 유지돼요.';

  @override
  String get engineAccountSignOutBody => '로그아웃하면 계정 모델을 사용할 수 없어요. 채팅, 파일, API 키는 모두 유지되며 언제든 다시 로그인할 수 있어요.';

  @override
  String get engineAccountSignOutUnknown => '계정 모델을 사용 중인 작업이 있는지 확인할 수 없어요. 실행 중인 작업이 있다면 로그아웃 시 즉시 중단돼요.';

  @override
  String get engineAccountSignOutFailed => '로그아웃하지 못했어요. 잠시 후 다시 시도해 주세요';

  @override
  String get engineAccountTitle => '계정';

  @override
  String get engineAccountRefresh => '새로고침';

  @override
  String get engineAccountDeepSeek => 'DeepSeek 계정';

  @override
  String get engineAccountProfileUnavailable => '지금은 계정 정보를 불러올 수 없어요';

  @override
  String get engineAccountBalance => '잔액';

  @override
  String get engineAccountBalanceHint => '계정 모델 요금은 잔액에서 차감돼요';

  @override
  String get engineAccountBalanceEngineOff => '엔진이 실행 중이 아니에요. 시작하면 잔액이 표시돼요';

  @override
  String get engineAccountTopUp => '충전하기';

  @override
  String get engineAccountUsageDetails => '사용량 내역';

  @override
  String get engineAccountToppedUpBalance => '충전 잔액';

  @override
  String get engineAccountGrantedBalance => '증정 잔액';

  @override
  String get engineAccountBalanceUnavailable => '지금은 잔액을 불러올 수 없어요';

  @override
  String get engineAccountNoKeyNeeded => '로그인하면 API 키가 필요 없어요';

  @override
  String get engineAccountUnsupported => '현재 엔진에서는 계정 로그인을 지원하지 않아요';

  @override
  String get engineAccountSignInDeepSeek => 'DeepSeek 계정으로 로그인';

  @override
  String get engineAccountAutoStart => '엔진이 꺼져 있어 로그인 시 자동으로 시작해요';

  @override
  String get engineAccountReplaceKey => '키 변경';

  @override
  String get engineAccountClearKeyTitle => 'API 키를 지울까요?';

  @override
  String get engineAccountClearKeyBody => '앱에 저장된 키를 삭제하며, 로컬 엔진이 실행 중이면 엔진의 키도 함께 삭제돼요.';

  @override
  String get engineAccountBrowserFailed => '브라우저를 열지 못했어요';

  @override
  String get engineAccountSignInSuccess => '로그인 완료';

  @override
  String get engineAccountAlmostReady => '거의 다 되었어요';

  @override
  String get engineAccountStartingEngine => '엔진 시작 중';

  @override
  String get engineAccountOpenSignInNext => '이어서 로그인 페이지가 열려요';

  @override
  String get engineAccountPreparingSignIn => '로그인 준비 중';

  @override
  String get engineAccountOpenDeepSeekNext => '곧 DeepSeek 로그인 페이지를 열어요';

  @override
  String get engineAccountFinishInBrowser => '브라우저에서 로그인을 완료해 주세요';

  @override
  String get engineAccountReturnToDsh => '로그인을 마치면 DSH Go로 돌아오세요';

  @override
  String get engineAccountFinishingSignIn => '로그인 마무리 중';

  @override
  String get engineAccountSavingSignIn => '로그인 정보 저장 중';

  @override
  String get engineAccountAwaitingResult => '아직 로그인 결과를 기다리고 있어요';

  @override
  String get engineAccountCopySignInLink => '로그인 링크 복사';

  @override
  String get engineAccountReopenSignIn => '로그인 페이지 다시 열기';

  @override
  String get engineAccountCancelSignIn => '로그인 취소';

  @override
  String get engineAccountSignInLinkCopied => '로그인 링크를 복사했어요';

  @override
  String get engineAccountSigningIn => '로그인 중';

  @override
  String get engineAccountSignedOut => '로그아웃됨';

  @override
  String get engineAccountUsageFact => '사용량은 계정 잔액에서 차감돼요';

  @override
  String get engineAccountBrowserFact => '브라우저에서 로그인하며 비밀번호는 DSH를 거치지 않아요';

  @override
  String get engineAccountCredentialsFact => '로그인 자격 증명은 이 기기에만 저장돼요';

  @override
  String get engineSubagentTitle => '서브 에이전트';

  @override
  String get engineAgentLoopTitle => '에이전트 루프';

  @override
  String get engineShellTitle => '명령 실행';

  @override
  String get engineSearchTitle => '웹 검색';

  @override
  String get engineSearchNewApiBadge => '새 API';

  @override
  String get engineGeneralTitle => '일반 설정';

  @override
  String get engineSettingsTitle => '엔진 매개변수';

  @override
  String get engineSettingsReadFailed => '설정을 불러오지 못했어요';

  @override
  String get engineSettingsRun => '런타임';

  @override
  String get engineSettingsPlugins => '플러그인';

  @override
  String get engineSettingsPluginInventory => '플러그인 목록';

  @override
  String get engineSettingsPluginStopped => '플러그인이 실행 중이 아니에요';

  @override
  String get engineSettingsEnablePlugin => '활성화한 뒤 설정할 수 있어요';

  @override
  String get engineSettingsNoEditableFields => '여기서 변경할 수 있는 설정이 없어요';

  @override
  String get engineFieldRestoreDefault => '기본값 복원';

  @override
  String get engineFieldDecrease => '줄이기';

  @override
  String get engineFieldIncrease => '늘리기';

  @override
  String get engineFieldRemove => '제거';

  @override
  String get engineFieldShow => '표시';

  @override
  String get engineFieldFromEnvironment => '실행 환경에서 제공됨';

  @override
  String get engineFieldItem => '항목';

  @override
  String get engineFieldAlreadyAdded => '이미 추가됨';

  @override
  String get engineFieldEnterName => '이름 입력';

  @override
  String get engineFieldEnterNumber => '숫자 입력';

  @override
  String get engineFieldValue => '값';

  @override
  String get engineFieldNew => '새로 만들기';

  @override
  String get engineFieldRequired => '필수';

  @override
  String get engineGeneralMissing => '이 호스트에는 일반 설정이 없어요';

  @override
  String get engineSettingsVersionRequired => 'DSH 0.2.1 이상이 필요해요';

  @override
  String get engineGeneralWebDisplay => '웹 표시';

  @override
  String get engineGeneralWebSending => '웹 전송';

  @override
  String get engineGeneralWebOnlyHint => '이 호스트의 DSH Web에만 적용되며 네이티브 채팅에는 영향을 주지 않아요';

  @override
  String get engineGeneralData => '데이터';

  @override
  String get engineSubagentModelsTitle => '서브 에이전트 모델';

  @override
  String get engineChatLogTitle => '대화 로그';

  @override
  String get engineThinkingTranslationTitle => '추론 과정 번역';

  @override
  String get enginePluginIndexesTitle => '플러그인 마켓 인덱스';

  @override
  String get enginePermissionTitle => '권한';

  @override
  String get engineAgentPresetsTitle => '에이전트 프리셋';

  @override
  String get engineDefaultModelTitle => '기본 모델';

  @override
  String get engineWebAppearanceTitle => '웹 화면 스타일';

  @override
  String get engineLanguageTitle => '언어';

  @override
  String get engineFieldCommandTimeout => '명령 시간 초과';

  @override
  String get engineFieldMaxOutput => '출력 한도';

  @override
  String get engineFieldMaxTimeout => '최대 요청 시간 초과';

  @override
  String get engineFieldMaxSpill => '임시 저장 파일 한도';

  @override
  String get engineFieldGracePeriod => '종료 유예 시간';

  @override
  String get engineFieldDefaultCwd => '기본 작업 디렉터리';

  @override
  String get engineFieldFollowChat => '채팅 따라가기';

  @override
  String get engineSubagentMaxDepth => '최대 재귀 깊이';

  @override
  String get engineFieldLayersUnit => '단계';

  @override
  String get engineSubagentMaxActive => '최대 동시 실행 수';

  @override
  String get engineFieldCountUnit => '개';

  @override
  String get engineSubagentAllowModelChoice => 'AI가 서브 에이전트 모델 선택 허용';

  @override
  String get engineSubagentAllowedModels => '사용 가능한 모델';

  @override
  String get engineAgentMaxParallelCalls => '단계당 최대 병렬 도구 호출';

  @override
  String get engineFieldSearchProvider => '검색 서비스';

  @override
  String get engineFieldFetchProvider => '웹 가져오기 서비스';

  @override
  String get engineFieldBaseUrl => '서비스 URL';

  @override
  String get engineSearchMaxUses => '요청당 최대 검색 횟수';

  @override
  String get engineFieldTimesUnit => '회';

  @override
  String get engineSearchHelperModel => '보조 모델';

  @override
  String get engineFieldApiVersion => 'API 버전';

  @override
  String get engineFieldMaxTokens => '최대 출력 길이';

  @override
  String get engineSearchResultsPerSearch => '검색당 결과 수';

  @override
  String get engineFieldResultsUnit => '건';

  @override
  String get engineSearchSendOriginalQuestion => '검색 시 원래 질문 함께 전송';

  @override
  String get engineChatLogUpload => 'DeepSeek에 대화 로그 업로드';

  @override
  String get engineTranslationProvider => '번역 서비스';

  @override
  String get engineTranslationAccountPaid => 'DeepSeek 계정 (유료)';

  @override
  String get engineTranslationApiPaid => 'DeepSeek API (유료)';

  @override
  String get engineTranslationTargetLanguage => '대상 언어';

  @override
  String get engineTranslationFollowLanguage => '인터페이스 언어 따르기';

  @override
  String get engineTranslationLanguageHint => 'auto 또는 언어 코드 입력 (예: ko, en, zh, ja)';

  @override
  String get enginePluginIndexSources => '인덱스 소스';

  @override
  String get enginePluginIndexUrl => '인덱스 URL';

  @override
  String get engineFieldHttpUrlHint => 'http:// 또는 https://로 시작하는 주소';

  @override
  String get enginePermissionNewChat => '새 채팅 기본 권한';

  @override
  String get engineAgentDefaultPreset => '기본 에이전트 프리셋';

  @override
  String get engineProviderTitle => '제공업체';

  @override
  String get engineModelTitle => '모델';

  @override
  String get engineFieldReasoningEffort => '추론 깊이';

  @override
  String get engineGeneralShowCodingView => '코드 작업 보기 표시';

  @override
  String get engineGeneralWorkDetails => '작업 단계 표시';

  @override
  String get engineFieldCompact => '간략';

  @override
  String get engineFieldStandard => '표준';

  @override
  String get engineFieldDetailed => '상세';

  @override
  String get engineFieldVerbose => '모두 펼침';

  @override
  String get engineGeneralCollapseTiming => '작업 단계 접기 시점';

  @override
  String get engineGeneralOnCompletion => '응답 완료 후';

  @override
  String get engineGeneralOnNewMessage => '새 메시지 도착 시';

  @override
  String get engineGeneralPerformanceUsage => '성능 및 사용량';

  @override
  String get engineGeneralLinkOpening => '링크 열기 방식';

  @override
  String get engineGeneralAppSidebar => '앱 내 사이드바';

  @override
  String get engineGeneralDefaultBrowser => '기본 브라우저';

  @override
  String get engineGeneralBusySend => 'AI 작업 중 전송';

  @override
  String get engineGeneralBusySendHint => '에이전트 채팅에도 동일하게 적용돼요';

  @override
  String get engineGeneralQueueSend => '대기열에 추가';

  @override
  String get engineGeneralSteerSend => '중간 개입 전송';

  @override
  String get engineFieldTheme => '테마';

  @override
  String get engineFieldFontSize => '글자 크기';

  @override
  String get engineFieldCodeFontSize => '코드 글자 크기';

  @override
  String get engineFieldTerminalFontSize => '터미널 글자 크기';

  @override
  String get engineFieldTextFont => '본문 글꼴';

  @override
  String get engineFieldCodeFont => '코드 글꼴';

  @override
  String get engineFieldTerminalFont => '터미널 글꼴';

  @override
  String get engineFieldInterfaceLanguage => '인터페이스 언어';

  @override
  String get engineFieldSecondsUnit => '초';

  @override
  String get engineFieldBytesUnit => '바이트';

  @override
  String get engineFieldGreaterThanZero => '0보다 큰 값';

  @override
  String get engineFieldEnterNumeric => '숫자를 입력해 주세요';

  @override
  String get engineFieldEnterInteger => '정수를 입력해 주세요';

  @override
  String get engineFieldInvalidFormat => '형식이 올바르지 않아요';

  @override
  String get engineFieldAddress => '주소';

  @override
  String get engineFieldToken => '토큰';

  @override
  String get engineFieldService => '서비스';

  @override
  String get engineFieldTimeout => '시간 초과';

  @override
  String get engineFieldQuantity => '개수';

  @override
  String get engineFieldMaxUses => '최대 횟수';

  @override
  String get engineFieldMaxRetries => '최대 재시도 횟수';

  @override
  String get engineFieldConcurrency => '동시 실행 수';

  @override
  String get engineFieldInterval => '간격';

  @override
  String get engineFieldPrompt => '프롬프트';

  @override
  String get engineFieldSystemPrompt => '시스템 프롬프트';

  @override
  String get engineFieldTemperature => '온도 (Temperature)';

  @override
  String get engineFieldDebugMode => '디버그 모드';

  @override
  String get engineFieldVerboseLogs => '상세 로그';

  @override
  String get engineFieldPath => '경로';

  @override
  String get engineFieldCwd => '작업 디렉터리';

  @override
  String get engineFieldCommand => '명령';

  @override
  String get engineFieldArguments => '인수';

  @override
  String get engineFieldEnvironment => '환경 변수';

  @override
  String get engineFieldHeaders => '요청 헤더';

  @override
  String get engineFieldProxy => '프록시';

  @override
  String get engineFieldAuto => '자동';

  @override
  String get engineFieldEnabled => '활성화됨';

  @override
  String get engineFieldOn => '켜짐';

  @override
  String get engineFieldOff => '꺼짐';

  @override
  String get engineFieldLow => '낮음';

  @override
  String get engineFieldMedium => '보통';

  @override
  String get engineFieldHigh => '높음';

  @override
  String get engineFieldMax => '최대';

  @override
  String get engineFieldNone => '없음';

  @override
  String get engineFieldModified => '수정됨';

  @override
  String get engineFieldLocked => '구성 파일에 의해 고정됨';

  @override
  String get engineFieldSharedWithModel => '모델과 공유됨';

  @override
  String get engineFieldNotConfigured => '구성되지 않음';

  @override
  String get engineFieldConfigured => '구성됨';

  @override
  String get engineSettingsMissing => '이 호스트에는 이 설정이 없어요';

  @override
  String get engineSettingsPluginDisabled => '관련 플러그인이 비활성화되어 있어요';

  @override
  String get engineSettingsReadOnly => '엔진 설정이 읽기 전용이라 보기만 할 수 있어요';

  @override
  String get engineSubagentSavedUnavailable => '저장되었지만 현재 사용할 수 없어요';

  @override
  String get engineSubagentKeepOneModel => '최소 한 개의 모델은 남겨 두어야 해요';

  @override
  String get engineSubagentLimits => '실행 제한';

  @override
  String get engineSubagentModelSelection => '모델 선택';

  @override
  String get engineSubagentPickFirstModel => '모델을 선택하면 적용돼요';

  @override
  String get engineSubagentReadModelsFailed => '모델을 불러오지 못했어요';

  @override
  String get engineSubagentNoModels => '아직 선택할 수 있는 모델이 없어요';

  @override
  String get engineSubagentConnectModel => '제공업체 추가';

  @override
  String get engineSearchDeepSeek => 'DeepSeek 검색';

  @override
  String get engineSearchNewApi => '새 검색 API';

  @override
  String get engineProviderDeleteBody => '이 제공업체와 API 키가 함께 삭제돼요. 이를 사용 중인 채팅은 다른 모델로 전환해야 해요.';

  @override
  String get engineProviderReadFailed => '제공업체를 불러오지 못했어요';

  @override
  String get engineProviderGone => '이 제공업체는 더 이상 존재하지 않아요';

  @override
  String get engineProviderProtocol => '프로토콜';

  @override
  String get engineProviderEnterKey => 'API 키 입력';

  @override
  String get engineProviderIssues => '문제';

  @override
  String get engineProviderRejectedConfig => '엔진이 일부 설정을 거부했어요';

  @override
  String get engineProviderConnection => '연결';

  @override
  String get engineProviderHeaders => '요청 헤더 (선택)';

  @override
  String get engineProviderHeadersWarning => '요청 헤더는 평문으로 저장되며 로그에서 마스킹되지 않아요. 민감한 비밀 값은 API 키나 자격 증명 참조를 사용해 주세요.';

  @override
  String get engineProviderHeaderName => '이름';

  @override
  String get engineProviderHeaderValue => '값';

  @override
  String get engineProviderHeaderAdd => '헤더 추가';

  @override
  String get engineProviderHeaderInvalidName => '이름은 영문자, 숫자, HTTP 토큰 기호만 사용할 수 있으며 공백이나 콜론은 넣을 수 없어요';

  @override
  String get engineProviderHeaderReserved => 'User-Agent는 엔진이 설정하므로 이 헤더를 제거해 주세요';

  @override
  String get engineProviderHeaderLocked => '엔진이 관리하는 항목이며 기존 설정이 유지돼요';

  @override
  String get engineProviderHeaderDuplicate => '요청 헤더 이름이 중복되었어요(대소문자 구분 없음)';

  @override
  String get engineProviderHeaderInvalidValue => '값은 한 줄 Latin-1 텍스트만 가능하며 줄바꿈이나 제어 문자(탭 제외)는 넣을 수 없어요';

  @override
  String get engineProviderDefaultUrl => '기본 URL';

  @override
  String get engineProviderKeyNotRequired => '필요 없음';

  @override
  String get engineProviderNoModels => '아직 모델이 없어요';

  @override
  String get engineProviderWebConfigured => '웹에서 구성된 제공업체라 여기서는 보기와 삭제만 가능해요';

  @override
  String get engineProviderDelete => '제공업체 삭제';

  @override
  String get engineProviderConfigFile => '엔진 구성 파일에서 제공되어 여기서 삭제할 수 없어요';

  @override
  String get engineProviderTesting => '테스트 중';

  @override
  String get engineProviderTestConnection => '연결 테스트';

  @override
  String get engineProviderKeyFirst => '먼저 API 키를 입력해 주세요';

  @override
  String get engineProviderNoDiscoveredModels => '서비스에서 모델을 반환하지 않았어요. 직접 추가해 주세요.';

  @override
  String get engineProviderNeedModel => '최소 한 개의 모델을 추가해 주세요';

  @override
  String get engineProviderEdit => '제공업체 편집';

  @override
  String get engineProviderAdd => '제공업체 추가';

  @override
  String get engineProviderBasicInfo => '기본 정보';

  @override
  String get engineProviderNameHint => '예: 내 게이트웨이';

  @override
  String get engineProviderCompatibleProtocol => '호환 프로토콜';

  @override
  String get engineProviderKeepStoredKey => '저장됨, 비워 두면 그대로 유지해요';

  @override
  String get engineProviderSaving => '저장 중';

  @override
  String get engineProviderWaitingEngine => '엔진 연결 대기 중';

  @override
  String get engineProviderFetchingModels => '모델 가져오는 중';

  @override
  String get engineProviderFetchModels => '모델 가져오기';

  @override
  String get engineProviderAddManually => '직접 추가';

  @override
  String get engineProviderManualModel => '모델 직접 추가';

  @override
  String get engineProviderModelId => '모델 ID';

  @override
  String get engineProviderSelectModels => '모델 선택';

  @override
  String get engineProviderSearchModels => '모델 검색';

  @override
  String get engineProviderDeselectAll => '전체 해제';

  @override
  String get engineProviderSelectAll => '전체 선택';

  @override
  String get engineProviderNoMatchingModels => '일치하는 모델이 없어요';

  @override
  String get engineProviderAlreadyAdded => '이미 추가됨';

  @override
  String get engineProviderReady => '사용 가능';

  @override
  String get engineProviderMissingKey => 'API 키 누락';

  @override
  String get engineProviderMisconfigured => '설정 오류';

  @override
  String get engineProviderInactive => '비활성화됨';

  @override
  String get engineProviderConfiguredInWeb => '웹에서 구성됨';

  @override
  String get engineProvidersTitle => '모델';

  @override
  String get engineProvidersNotConnected => '엔진에 연결되지 않았어요';

  @override
  String get engineProvidersStartEngine => '엔진을 시작하면 제공업체를 추가할 수 있어요';

  @override
  String get engineProvidersUnsupported => '지금은 사용자 지정 제공업체를 불러올 수 없어요';

  @override
  String get engineProvidersUnavailableBody =>
      '호스트가 사용자 지정 제공업체 설정을 제공하지 않아요. 주로 가져온 모델 설정 오류 등으로 모델 플러그인이 시작되지 않았거나 호스트의 DSH 버전이 0.2.1 미만일 수 있어요. 플러그인 페이지에서 로드에 실패한 플러그인이 있는지 확인하거나 엔진을 재시작한 뒤 다시 시도해 주세요.';

  @override
  String get engineProvidersNotConfiguredHere => '이 호스트에 구성되지 않음';

  @override
  String get engineProvidersSigningIn => '로그인 중…';

  @override
  String get engineProvidersSignInOrKey => '로그인하거나 API 키를 입력해 주세요';

  @override
  String get engineProvidersOfficial => '공식';

  @override
  String get engineProvidersChatGptOfficial => 'ChatGPT 공식 구독';

  @override
  String get engineSubscriptionReconnectAccount => '이전 계정으로 로그인';

  @override
  String get engineSubscriptionUseAnotherAccount => '다른 계정 사용';

  @override
  String get engineSubscriptionPlanNotEnabled => '이 인증으로는 ChatGPT 구독 모델을 사용할 수 없어요.';

  @override
  String get engineSubscriptionRevocationUnconfirmed => '이 기기에서는 로그아웃되었지만 OpenAI 측 권한 해지 여부는 확인하지 못했어요.';

  @override
  String get engineProvidersSubscription => '구독';

  @override
  String get engineProvidersCustom => '사용자 지정';

  @override
  String get engineProvidersCompatibleHint => 'OpenAI 및 Anthropic 호환 서비스';

  @override
  String get engineProvidersReadOnly => '엔진 설정이 읽기 전용이라 추가할 수 없어요';

  @override
  String get engineSubscriptionSignOutBody => '해당 모델이 모델 선택 목록에서 제거돼요.';

  @override
  String get engineSubscriptionNoModels => '모델 없음';

  @override
  String get engineSubscriptionModelsFailed => '모델을 불러오지 못했어요';

  @override
  String get engineSubscriptionPreparing => '준비 중…';

  @override
  String get engineSubscriptionCancelled => '로그인을 취소했어요';

  @override
  String get engineSubscriptionIncomplete => '로그인이 완료되지 않았어요';

  @override
  String get engineSubscriptionWaitingSignIn => '로그인 대기 중…';

  @override
  String get engineSubscriptionReopen => '다시 열기';

  @override
  String get engineSubscriptionCode => '인증 코드';

  @override
  String get engineSubscriptionWaitingVerification => '인증 대기 중…';

  @override
  String get engineSubscriptionCopyCode => '인증 코드 복사';

  @override
  String get engineSubscriptionOpenVerification => '인증 페이지 열기';

  @override
  String get engineSubscriptionPasteRedirect => '이동된 URL 붙여넣기';

  @override
  String get engineSubscriptionPasteCode => '인증 코드 붙여넣기';

  @override
  String get engineSubscriptionPasteHere => '여기에 붙여넣기';

  @override
  String get engineSubscriptionConfirm => '확인';

  @override
  String get engineSubscriptionTryAgain => '다시 시도';

  @override
  String engineAccountWelcome(String name) {
    return '환영해요, $name';
  }

  @override
  String engineLayerCount(int count) {
    return '$count단계';
  }

  @override
  String engineFieldDefaultValue(String value) {
    return '기본값 $value';
  }

  @override
  String engineFieldDefaultValueUnit(String value, String unit) {
    return '기본값 $value $unit';
  }

  @override
  String engineFieldCurrentValue(String value) {
    return '현재 $value';
  }

  @override
  String engineFieldRemoveItem(String name) {
    return '$name 제거';
  }

  @override
  String engineFieldAddItem(String item) {
    return '$item 추가';
  }

  @override
  String engineFieldItemIndex(int index) {
    return '$index번째 항목';
  }

  @override
  String engineFieldByteCount(int count) {
    return '$count바이트';
  }

  @override
  String engineFieldHours(String value) {
    return '$value시간';
  }

  @override
  String engineFieldMinutes(String value) {
    return '$value분';
  }

  @override
  String engineFieldSeconds(String value) {
    return '$value초';
  }

  @override
  String engineFieldMilliseconds(String value) {
    return '${value}ms';
  }

  @override
  String engineFieldPositiveMax(String max) {
    return '0 초과, 최대 $max';
  }

  @override
  String engineFieldMin(String min) {
    return '$min 이상';
  }

  @override
  String engineFieldMaxBound(String max) {
    return '$max 이하';
  }

  @override
  String engineFieldBelowMin(String min) {
    return '$min 이상이어야 해요';
  }

  @override
  String engineFieldAboveMax(String max) {
    return '$max 이하여야 해요';
  }

  @override
  String engineFieldMultiple(String step) {
    return '$step의 배수여야 해요';
  }

  @override
  String engineFieldMinCharacters(int count) {
    return '최소 $count자 이상';
  }

  @override
  String engineFieldMaxCharacters(int count) {
    return '최대 $count자 이하';
  }

  @override
  String engineSubagentUnavailableProvider(String provider) {
    return '$provider · 현재 사용 불가';
  }

  @override
  String engineProviderDeleteTitle(String name) {
    return '\'$name\' 제공업체를 삭제할까요?';
  }

  @override
  String engineProviderDeleteFailed(String error) {
    return '삭제하지 못했어요: $error';
  }

  @override
  String engineProviderModelCount(int count) {
    return '모델 · $count';
  }

  @override
  String engineProviderContext(String size) {
    return '컨텍스트 $size';
  }

  @override
  String engineProviderTestPassed(int count) {
    return '연결 정상 · 모델 $count개 확인됨';
  }

  @override
  String engineProviderCompletedUrl(String url) {
    return '$url 주소로 자동 보완됨';
  }

  @override
  String engineProviderSaveFailed(String error) {
    return '저장하지 못했어요: $error';
  }

  @override
  String engineProviderCandidateCount(int count) {
    return '총 $count개';
  }

  @override
  String engineProviderAddModels(int count) {
    return '모델 $count개 추가';
  }

  @override
  String engineProviderModels(int count) {
    return '모델 $count개';
  }

  @override
  String engineProvidersSummary(int total, int ready) {
    return '제공업체 $total개 · $ready개 사용 가능';
  }

  @override
  String engineProvidersAccount(String name) {
    return '계정 · $name';
  }

  @override
  String engineProvidersSignedInAccount(String account) {
    return '로그인됨 · $account';
  }

  @override
  String engineSubscriptionSignIn(String provider) {
    return '$provider 로그인';
  }

  @override
  String engineSubscriptionSignOutTitle(String provider) {
    return '$provider에서 로그아웃할까요?';
  }

  @override
  String engineSubscriptionSignOutFailed(String error) {
    return '로그아웃하지 못했어요: $error';
  }

  @override
  String engineSubscriptionCodeSemantics(String code) {
    return '인증 코드 $code';
  }

  @override
  String engineFieldItemCount(int count) {
    return '$count개';
  }

  @override
  String engineFieldUseCount(int count) {
    return '$count회';
  }

  @override
  String engineFieldResultCount(int count) {
    return '$count건';
  }

  @override
  String engineFieldMinCharactersDecimal(String bound) {
    return '최소 $bound자 이상';
  }

  @override
  String engineFieldMaxCharactersDecimal(String bound) {
    return '최대 $bound자 이하';
  }

  @override
  String engineLayerValue(String value) {
    return '$value단계';
  }

  @override
  String engineFieldEnterPositiveRange(String max) {
    return '0보다 크고 $max 이하인 숫자를 입력해 주세요';
  }

  @override
  String engineFieldEnterBoundedRange(String min, String max) {
    return '$min~$max 사이의 숫자를 입력해 주세요';
  }

  @override
  String get engineModelTokenLimits => '토큰 한도';

  @override
  String get engineModelContextLength => '컨텍스트 길이';

  @override
  String get engineModelContextOverrideHint => '비워 두면 제공업체 기본값을 써요. 값을 높이면 엔진이 새 한도를 기준으로 컨텍스트 사용량과 압축을 계산해요.';

  @override
  String get engineModelMaxOutput => '최대 출력';

  @override
  String engineModelDefaultSize(String size) {
    return '기본 $size';
  }

  @override
  String get engineModelCapabilities => '기능';

  @override
  String get engineModelInputType => '입력 유형';

  @override
  String get engineModelInputText => '텍스트';

  @override
  String get engineModelInputTextImage => '텍스트 및 이미지';

  @override
  String get engineModelThinking => '추론';

  @override
  String get engineModelVision => '이미지 인식';

  @override
  String get engineModelLevels => '선택 가능 단계';

  @override
  String get engineModelNeedLevel => '최소 한 개 단계를 선택해 주세요';

  @override
  String get engineFieldEditOnWeb => 'DSH Web에서 이 항목 편집';

  @override
  String get engineSettingsHostChanged => '호스트가 바뀌었어요. 설정을 다시 연 뒤 편집해 주세요.';

  @override
  String get engineSecretTargetChanged => '이 항목이 변경되었어요. 다시 연 뒤 편집해 주세요.';

  @override
  String engineSettingsGroupCount(int count) {
    return '설정 $count개';
  }

  @override
  String get engineGeneralFoldedReplies => '접힌 뒤 표시할 응답';

  @override
  String get engineGeneralFoldedAll => '전체 응답';

  @override
  String get engineGeneralFoldedFinal => '최종 답변만';

  @override
  String get engineGeneralParallelUploads => '동시 업로드 파일 수';

  @override
  String get enginePersonaTitle => '페르소나';

  @override
  String get enginePersonaPrefix => '페르소나 접두사';

  @override
  String get enginePersonaSuffix => '페르소나 접미사';

  @override
  String get enginePersonaFooter => '시스템 프롬프트의 맨 앞과 맨 뒤에 추가되며 다음 턴부터 적용돼요. 이중 중괄호로 변수를 참조할 수 있으며 변수명이 틀리면 해당 턴이 실패해요.';

  @override
  String get engineActionCards => '맞춤 추천';

  @override
  String get engineActionCardsHint => '답변 아래에 추천 카드를 표시해요';

  @override
  String get featuresCordisSubtitle => '동적 플러그인 · 엔진 재시작 시 초기화됨';

  @override
  String get featuresCordisUnavailable => '이 연결에서는 Cordis를 볼 수 없어요';

  @override
  String get featuresCordisRemoteUnavailable => 'DSH Remote 릴레이 연결에서는 사용할 수 없어요';

  @override
  String get featuresCordisReadFailed => '플러그인을 불러오지 못했어요';

  @override
  String get featuresCordisEmpty => '아직 동적 플러그인이 없어요';

  @override
  String get featuresCordisEmptyHint => '플러그인이 생성되면 여기에 표시돼요';

  @override
  String get featuresCurrentChat => '현재 채팅';

  @override
  String get featuresOtherChats => '다른 채팅';

  @override
  String featuresPresetDefaultSet(String name) {
    return '새 채팅에서 \'$name\' 프리셋을 사용해요';
  }

  @override
  String get featuresPresetDefaultFailed => '기본값으로 설정하지 못했어요';

  @override
  String featuresPresetDeleteTitle(String name) {
    return '\'$name\' 프리셋을 삭제할까요?';
  }

  @override
  String get featuresPresetDeleteHint => '새 채팅에서는 더 이상 선택할 수 없지만 이미 시작한 채팅에는 영향을 주지 않아요.';

  @override
  String get featuresDeleted => '삭제됨';

  @override
  String get featuresDeleteFailed => '삭제하지 못했어요';

  @override
  String get featuresPresetAlreadyDefault => '이미 새 채팅 기본값이에요';

  @override
  String get featuresPresetSetDefault => '새 채팅 기본값으로 설정';

  @override
  String get featuresPresetViewConfig => '구성 보기';

  @override
  String get featuresPresetDuplicate => '새 프리셋으로 복제';

  @override
  String get featuresPresetDefaultDeleteHint => '먼저 다른 프리셋을 새 채팅 기본값으로 설정해 주세요';

  @override
  String get featuresAgentPresets => '에이전트 프리셋';

  @override
  String get featuresAgentPresetsSubtitle => '새 채팅의 도구와 동작 방식';

  @override
  String get featuresNew => '새로 만들기';

  @override
  String get featuresPresetsReadFailed => '에이전트 프리셋을 불러오지 못했어요';

  @override
  String get featuresLoadFailed => '불러오지 못했어요';

  @override
  String get featuresNewChatDefault => '새 채팅 기본값';

  @override
  String get featuresEmptyDocument => '(비어 있음)';

  @override
  String get featuresReadFailed => '읽지 못했어요';

  @override
  String featuresTodayTime(String time) {
    return '오늘 $time';
  }

  @override
  String featuresTomorrowTime(String time) {
    return '내일 $time';
  }

  @override
  String featuresYesterdayTime(String time) {
    return '어제 $time';
  }

  @override
  String featuresScheduleSummaryNext(String rule, String time) {
    return '$rule · 다음 $time';
  }

  @override
  String get featuresEnded => '종료됨';

  @override
  String featuresScheduleSummaryEnded(String time) {
    return '종료됨 · $time 실행됨';
  }

  @override
  String featuresJobElapsed(String span) {
    return '$span 실행 중';
  }

  @override
  String featuresJobDuration(String span) {
    return '$span 소요';
  }

  @override
  String get featuresPermissionReadOnly => '읽기 전용';

  @override
  String get featuresPermissionWorkspaceWrite => '워크스페이스 내 수정';

  @override
  String get featuresPermissionFullAccess => '전체 권한';

  @override
  String get featuresPermissionAutoReview => '자동 검토';

  @override
  String get featuresPermissionCustom => '사용자 지정';

  @override
  String get featuresPermissionReadOnlyHint => '파일을 보기만 하고 수정하지 않아요';

  @override
  String get featuresPermissionWorkspaceWriteHint => '워크스페이스 안의 파일은 수정하고 범위를 벗어나면 먼저 물어봐요';

  @override
  String get featuresPermissionFullAccessHint => '묻지 않고 바로 실행해요';

  @override
  String get featuresPermissionAutoReviewHint => '모델이 매 작업을 검토하고 애매하면 먼저 물어봐요';

  @override
  String get featuresPresetStandard => '표준 모드';

  @override
  String get featuresPresetPtc => 'PTC 모드';

  @override
  String get featuresPresetMinimal => '미니멀 모드';

  @override
  String get featuresPresetCreator => '크리에이터 모드';

  @override
  String get featuresPresetStandardDescription => '코드, 파일, 자료 조사 등 대부분의 작업에 적합해요';

  @override
  String get featuresPresetPtcDescription => '도구를 일괄 호출한 뒤 필터링, 분석, 요약해요';

  @override
  String get featuresPresetMinimalDescription => '터미널과 이미지 보기만 사용해 테스트와 비교에 적합해요';

  @override
  String get featuresPresetCreatorDescription => '에이전트가 플러그인을 작성해 DSH를 직접 맞춤 설정해요';

  @override
  String featuresHostUnreachable(String name) {
    return '\'$name\'에 연결할 수 없어요';
  }

  @override
  String featuresHostConnecting(String name) {
    return '\'$name\'에 연결 중…';
  }

  @override
  String get featuresJobs => '백그라운드 작업';

  @override
  String get featuresJobsSubtitle => '엔진 재시작 시 초기화됨';

  @override
  String get featuresJobsReadFailed => '백그라운드 작업을 불러오지 못했어요';

  @override
  String get featuresJobsEmpty => '백그라운드 작업이 없어요';

  @override
  String get featuresJobsEmptyHint => '개발 서버 같은 명령이 여기에 표시돼요';

  @override
  String featuresJobsEndedCount(int count) {
    return '종료됨 · $count';
  }

  @override
  String get featuresJobStopTitle => '이 작업을 중지할까요?';

  @override
  String get featuresJobAlreadyEnded => '작업이 이미 끝났어요';

  @override
  String get featuresJobStopFailed => '중지하지 못했어요';

  @override
  String get featuresJobOutput => '작업 출력';

  @override
  String get featuresOutput => '출력';

  @override
  String featuresJobRecentLines(int count) {
    return '최근 $count줄';
  }

  @override
  String get featuresJobOutputSubject => 'DSH 작업 출력';

  @override
  String get featuresJobOutputReadFailed => '출력을 읽지 못했어요';

  @override
  String get featuresJobOutputWaiting => '출력 대기 중…';

  @override
  String get featuresJobOutputEmpty => '출력이 없어요';

  @override
  String get featuresPermissionAutoTitle => '자동 검토를 켤까요?';

  @override
  String get featuresPermissionAutoWarning => '매 작업의 허용 여부를 모델이 판단하며 오판할 수 있어요.';

  @override
  String get featuresSwitchFailed => '전환하지 못했어요';

  @override
  String get featuresPermissions => '권한';

  @override
  String get featuresPermissionsSubtitle => '명령을 실행하거나 파일을 수정하기 전에 물어볼지 설정해요';

  @override
  String get featuresPermissionsReadFailed => '권한 설정을 불러오지 못했어요';

  @override
  String get featuresPermissionCustomHint => '현재 사용자 지정 권한을 사용 중이에요. 프리셋을 선택하면 덮어씌워져요';

  @override
  String get featuresModuleInstructions => '워크스페이스 지침 로드';

  @override
  String get featuresModuleTime => '시간 인식';

  @override
  String get featuresModuleBash => 'Bash 명령 도구';

  @override
  String get featuresModulePersistentBash => '지속 Bash 도구';

  @override
  String get featuresModulePowerShell => 'PowerShell 명령 도구';

  @override
  String get featuresModuleFiles => '파일 읽기/쓰기 도구';

  @override
  String get featuresModuleFileSearch => '파일 검색 도구';

  @override
  String get featuresModuleJobs => '백그라운드 작업 도구';

  @override
  String get featuresModuleSchedule => '자동화 작업 도구';

  @override
  String get featuresModuleLocalSkills => '로컬 스킬 로드';

  @override
  String get featuresModuleSkillTool => '스킬 로드 도구';

  @override
  String get featuresModuleGoalCommand => '목표 관리 명령';

  @override
  String get featuresModuleGoalTool => '목표 관리 도구';

  @override
  String get featuresModulePlan => '계획 모드';

  @override
  String get featuresModuleCompaction => '컨텍스트 압축';

  @override
  String get featuresModuleCompactCommand => '컨텍스트 압축 명령';

  @override
  String get featuresModuleAskUser => '사용자 질문 도구';

  @override
  String get featuresModuleTodo => '할 일 목록 도구';

  @override
  String get featuresModuleWeb => '웹 검색 및 가져오기 도구';

  @override
  String get featuresModulePresent => '파일 전달 도구';

  @override
  String get featuresModuleCordis => '플러그인 API 조회 도구';

  @override
  String get featuresModuleSubagent => '서브 에이전트 위임 도구';

  @override
  String get featuresModuleSubagentControl => '서브 에이전트 제어 도구';

  @override
  String get featuresModuleWorkflow => '워크플로 도구';

  @override
  String get featuresModulePluginManager => '플러그인 관리 도구';

  @override
  String get featuresModulePluginMarket => '플러그인 마켓 도구';

  @override
  String get featuresModuleToolCalls => '도구 호출 방식';

  @override
  String get featuresModuleTerminal => '지속 터미널 서비스';

  @override
  String get featuresModulePersona => '에이전트 페르소나';

  @override
  String get featuresGroupDelegation => '서브 에이전트 위임';

  @override
  String get featuresGroupTerminal => '지속 터미널';

  @override
  String get featuresPresetIdRequired => 'ID를 입력해 주세요';

  @override
  String get featuresPresetIdLength => '최대 40자까지 입력할 수 있어요';

  @override
  String get featuresPresetIdFormat => '소문자, 숫자, 하이픈(-)만 사용할 수 있어요';

  @override
  String get featuresPresetIdTaken => '이미 사용 중인 ID예요';

  @override
  String featuresPresetCopyName(String name) {
    return '$name 사본';
  }

  @override
  String get featuresPresetBasedOn => '기반';

  @override
  String get featuresNameRequired => '이름을 입력해 주세요';

  @override
  String get featuresCreatorOpenFailed => '크리에이터 모드를 열지 못했어요';

  @override
  String get featuresPresetNameHint => '예: 코드 리뷰';

  @override
  String get featuresPresetId => 'ID';

  @override
  String get featuresPresetIdHint => '소문자, 숫자, 하이픈(-)';

  @override
  String get featuresPresetDescription => '설명';

  @override
  String get featuresPresetDescriptionHint => '어떤 용도인지 한 문장으로 설명해 주세요';

  @override
  String get featuresPresetConfigReadFailed => '프리셋 구성을 불러오지 못했어요';

  @override
  String get featuresPresetCreateTitle => '새 에이전트 프리셋';

  @override
  String get featuresPresetDuplicateTitle => '에이전트 프리셋 복제';

  @override
  String get featuresPresetEditTitle => '에이전트 프리셋 편집';

  @override
  String get featuresCreatorOpening => '크리에이터 모드 여는 중';

  @override
  String get featuresWaitingEngine => '엔진 연결 대기 중';

  @override
  String get featuresCreatorUnavailable => '크리에이터 모드를 사용할 수 없어요';

  @override
  String get featuresPresetStartUpdate => '업데이트 시작';

  @override
  String get featuresPresetStartCreate => '생성 시작';

  @override
  String get featuresPresetSystemPrompt => '시스템 프롬프트';

  @override
  String get featuresPresetSystemPromptHint => '역할과 작업 방식';

  @override
  String get featuresPresetReplaceSystemPrompt => '시스템 프롬프트 전체 교체';

  @override
  String get featuresPresetTools => '도구';

  @override
  String get featuresSkills => '스킬';

  @override
  String get featuresPresetContextModes => '컨텍스트 및 모드';

  @override
  String get featuresCronMinute => '분';

  @override
  String get featuresCronHour => '시';

  @override
  String get featuresDate => '날짜';

  @override
  String get featuresCronMonth => '월';

  @override
  String get featuresCronWeekday => '요일';

  @override
  String get featuresCronRequired => '5개 필드의 Cron 표현식을 입력해 주세요';

  @override
  String get featuresCronWhitespace => '앞뒤 공백을 넣을 수 없어요';

  @override
  String featuresCronFieldCount(int count) {
    return '5개 필드가 필요하지만 현재 $count개예요';
  }

  @override
  String featuresCronInvalidField(int index, String name) {
    return '$index번째 필드($name) 형식이 올바르지 않아요';
  }

  @override
  String get featuresWeekdayMon => '월';

  @override
  String get featuresWeekdayTue => '화';

  @override
  String get featuresWeekdayWed => '수';

  @override
  String get featuresWeekdayThu => '목';

  @override
  String get featuresWeekdayFri => '금';

  @override
  String get featuresWeekdaySat => '토';

  @override
  String get featuresWeekdaySun => '일';

  @override
  String get featuresMonthJan => '1월';

  @override
  String get featuresMonthFeb => '2월';

  @override
  String get featuresMonthMar => '3월';

  @override
  String get featuresMonthApr => '4월';

  @override
  String get featuresMonthMay => '5월';

  @override
  String get featuresMonthJun => '6월';

  @override
  String get featuresMonthJul => '7월';

  @override
  String get featuresMonthAug => '8월';

  @override
  String get featuresMonthSep => '9월';

  @override
  String get featuresMonthOct => '10월';

  @override
  String get featuresMonthNov => '11월';

  @override
  String get featuresMonthDec => '12월';

  @override
  String featuresWeekdayName(String day) {
    return '$day요일';
  }

  @override
  String featuresCronWeekdayRange(String first, String last) {
    return '$first~$last';
  }

  @override
  String featuresCronEveryDay(String months) {
    return '매일$months';
  }

  @override
  String featuresCronMonthDays(String days, String months) {
    return '매월 $days일$months';
  }

  @override
  String featuresCronMonthDaysAndWeekdays(String days, String weekdays, String months) {
    return '매월 $days일이면서 $weekdays$months';
  }

  @override
  String featuresCronMonthDaysOrWeekdays(String days, String weekdays, String months) {
    return '매월 $days일 또는 $weekdays$months';
  }

  @override
  String featuresCronHourRange(String first, String last) {
    return '$first~$last';
  }

  @override
  String get featuresEveryMinute => '매분';

  @override
  String featuresCronEveryMinutes(int count) {
    return '$count분마다';
  }

  @override
  String get featuresEveryHour => '매시간';

  @override
  String featuresCronHourlyMinutes(String minutes) {
    return '매시간 $minutes분';
  }

  @override
  String featuresCronHoursEveryMinute(String hours) {
    return '$hours시 매분';
  }

  @override
  String featuresCronHoursEveryMinutes(String hours, int count) {
    return '$hours시 $count분마다';
  }

  @override
  String featuresCronEveryHours(int count) {
    return '$count시간마다';
  }

  @override
  String featuresCronHoursMinutes(String hours, String minutes) {
    return '$hours시 $minutes분';
  }

  @override
  String get featuresRepeatDaily => '매일';

  @override
  String get featuresRepeatWeekdays => '평일';

  @override
  String get featuresRepeatWeekly => '매주';

  @override
  String get featuresRepeatMonthly => '매월';

  @override
  String get featuresRepeatInterval => '간격';

  @override
  String get featuresRepeatOnce => '한 번만';

  @override
  String get featuresRepeatAdvanced => '고급';

  @override
  String get featuresRepeatCustom => '사용자 지정';

  @override
  String get featuresIntervalSeconds => '초';

  @override
  String get featuresZoneUnavailable => '시간대를 사용할 수 없어요';

  @override
  String get featuresChooseDay => '하루 이상 선택해 주세요';

  @override
  String get featuresIntervalMinimum => '간격은 1 이상이어야 해요';

  @override
  String get featuresMinimumMinute => '최소 1분 이상이어야 해요';

  @override
  String get featuresTimeDoesNotExist => '이 시간대에는 해당 시각이 존재하지 않아요';

  @override
  String get featuresChooseFutureTime => '미래의 시각을 선택해 주세요';

  @override
  String get featuresCronNeverRuns => '이 표현식은 실행되지 않아요';

  @override
  String featuresRuleDaily(String time) {
    return '매일 $time';
  }

  @override
  String featuresRuleWeekdays(String time) {
    return '매주 평일 $time';
  }

  @override
  String featuresRuleWeekends(String time) {
    return '매주 주말 $time';
  }

  @override
  String featuresRuleWeekly(String days, String time) {
    return '매주 $days $time';
  }

  @override
  String featuresRuleMonthly(String days, String time) {
    return '매월 $days일 $time';
  }

  @override
  String get featuresRepeat => '반복';

  @override
  String get featuresChat => '채팅';

  @override
  String get featuresWorkspace => '워크스페이스';

  @override
  String get featuresInstructionRequired => '지침을 입력해 주세요';

  @override
  String featuresScheduleSaveError(String reason) {
    return '저장하지 못했어요: $reason';
  }

  @override
  String featuresScheduleCreateError(String reason) {
    return '만들지 못했어요: $reason';
  }

  @override
  String get featuresScheduleNameHint => '예: 매일 스탠드업 알림';

  @override
  String get featuresScheduleInstruction => '지침';

  @override
  String get featuresScheduleInstructionHint => '예: 어제 커밋을 정리해서 요약해 줘';

  @override
  String get featuresScheduleRunTime => '실행 시각';

  @override
  String get featuresScheduleOpenChat => '채팅에서 보기';

  @override
  String get featuresScheduleEditTitle => '자동화 작업 편집';

  @override
  String get featuresScheduleCreateTitle => '새 자동화 작업';

  @override
  String get featuresScheduleSaving => '저장 중';

  @override
  String get featuresScheduleCreating => '채팅에서 만드는 중';

  @override
  String get featuresTime => '시간';

  @override
  String get featuresNotSelected => '선택되지 않음';

  @override
  String featuresMonthDaysLabel(String days) {
    return '$days일';
  }

  @override
  String get featuresTimeZone => '시간대';

  @override
  String get featuresScheduleRunLocation => '실행 위치';

  @override
  String get featuresJustCreatedChat => '방금 만든 채팅';

  @override
  String get featuresModel => '모델';

  @override
  String get featuresRequestRefused => '엔진이 이 요청을 수락하지 않았어요';

  @override
  String get featuresScheduleNotFound => '이 자동화 작업은 더 이상 존재하지 않아요';

  @override
  String get featuresScheduleEndedError => '이미 종료된 작업이라 편집할 수 없어요';

  @override
  String get featuresScheduleConflict => '작업이 방금 변경되었어요. 돌아간 뒤 다시 시도해 주세요';

  @override
  String get featuresScheduleInvalidPrompt => '이름과 지침을 입력해 주세요. 이름은 최대 120자까지 가능해요.';

  @override
  String get featuresScheduleInvalidTime => '실행 시각이 올바르지 않아요';

  @override
  String get featuresScheduleIntervalTooShort => '간격은 최소 1분 이상이어야 해요';

  @override
  String get featuresScheduleTimeOutOfRange => '시각이 허용 범위를 벗어났어요';

  @override
  String get featuresScheduleSubagentError => '이 채팅에서는 자동화 작업을 받을 수 없어요';

  @override
  String get featuresEvery => '매';

  @override
  String get featuresCronExpression => 'Cron 표현식';

  @override
  String get featuresCronFieldGuide => '분  시  일  월  요일';

  @override
  String featuresZoneTimeSuffix(String city) {
    return ' ($city 시각)';
  }

  @override
  String get featuresScheduleNextLocal => '다음 실행 (이 기기 시각)';

  @override
  String get featuresScheduleNext => '다음 실행';

  @override
  String featuresMonthDayChoice(int day) {
    return '$day일';
  }

  @override
  String get featuresZonesCommon => '자주 사용';

  @override
  String get featuresZonesAll => '전체';

  @override
  String get featuresZoneSearchHint => '도시, 시간대 또는 UTC 오프셋 검색';

  @override
  String get featuresZonesNoMatch => '일치하는 시간대가 없어요';

  @override
  String get featuresZoneUTC => '협정 세계시';

  @override
  String get featuresZoneShanghai => '상하이';

  @override
  String get featuresZoneUrumqi => '우루무치';

  @override
  String get featuresZoneHongKong => '홍콩';

  @override
  String get featuresZoneMacau => '마카오';

  @override
  String get featuresZoneTaipei => '타이베이';

  @override
  String get featuresZoneTokyo => '도쿄';

  @override
  String get featuresZoneSeoul => '서울';

  @override
  String get featuresZoneSingapore => '싱가포르';

  @override
  String get featuresZoneKualaLumpur => '쿠알라룸푸르';

  @override
  String get featuresZoneBangkok => '방콕';

  @override
  String get featuresZoneHoChiMinh => '호찌민시';

  @override
  String get featuresZoneJakarta => '자카르타';

  @override
  String get featuresZoneManila => '마닐라';

  @override
  String get featuresZoneKolkata => '콜카타';

  @override
  String get featuresZoneDubai => '두바이';

  @override
  String get featuresZoneJerusalem => '예루살렘';

  @override
  String get featuresZoneLondon => '런던';

  @override
  String get featuresZoneDublin => '더블린';

  @override
  String get featuresZoneLisbon => '리스본';

  @override
  String get featuresZoneParis => '파리';

  @override
  String get featuresZoneBerlin => '베를린';

  @override
  String get featuresZoneMadrid => '마드리드';

  @override
  String get featuresZoneRome => '로마';

  @override
  String get featuresZoneAmsterdam => '암스테르담';

  @override
  String get featuresZoneZurich => '취리히';

  @override
  String get featuresZoneStockholm => '스톡홀름';

  @override
  String get featuresZoneWarsaw => '바르샤바';

  @override
  String get featuresZoneAthens => '아테네';

  @override
  String get featuresZoneIstanbul => '이스탄불';

  @override
  String get featuresZoneMoscow => '모스크바';

  @override
  String get featuresZoneCairo => '카이로';

  @override
  String get featuresZoneJohannesburg => '요하네스버그';

  @override
  String get featuresZoneLagos => '라고스';

  @override
  String get featuresZoneNewYork => '뉴욕';

  @override
  String get featuresZoneToronto => '토론토';

  @override
  String get featuresZoneChicago => '시카고';

  @override
  String get featuresZoneDenver => '덴버';

  @override
  String get featuresZonePhoenix => '피닉스';

  @override
  String get featuresZoneLosAngeles => '로스앤젤레스';

  @override
  String get featuresZoneVancouver => '밴쿠버';

  @override
  String get featuresZoneAnchorage => '앵커리지';

  @override
  String get featuresZoneMexicoCity => '멕시코시티';

  @override
  String get featuresZoneBogota => '보고타';

  @override
  String get featuresZoneLima => '리마';

  @override
  String get featuresZoneSantiago => '산티아고';

  @override
  String get featuresZoneSaoPaulo => '상파울루';

  @override
  String get featuresZoneBuenosAires => '부에노스아이레스';

  @override
  String get featuresZoneHonolulu => '호놀룰루';

  @override
  String get featuresZoneAuckland => '오클랜드';

  @override
  String get featuresZoneSydney => '시드니';

  @override
  String get featuresZoneMelbourne => '멜버른';

  @override
  String get featuresZoneBrisbane => '브리즈번';

  @override
  String get featuresZonePerth => '퍼스';

  @override
  String get featuresScheduleCreated => '생성됨';

  @override
  String get featuresSchedulesReadFailed => '자동화 작업을 불러오지 못했어요';

  @override
  String get featuresSchedulesEmpty => '아직 자동화 작업이 없어요';

  @override
  String get featuresSchedulesEmptyHint => '지정한 시각에 채팅으로 자동 전송해 실행해요';

  @override
  String get featuresScheduleNewTask => '새 작업';

  @override
  String get featuresSchedulesNoMatch => '일치하는 작업이 없어요';

  @override
  String get featuresSchedulesNoActive => '활성화된 작업이 없어요';

  @override
  String get featuresSchedulesNoEnded => '종료된 작업이 없어요';

  @override
  String get featuresSchedules => '자동화 작업';

  @override
  String get featuresSchedulesSubtitle => '지정한 시각에 원래 채팅으로 자동 전송해요';

  @override
  String get featuresSchedulesSearch => '작업 검색';

  @override
  String featuresSchedulesAllCount(int count) {
    return '전체 $count';
  }

  @override
  String get featuresScheduleUntitled => '제목 없는 작업';

  @override
  String get featuresScheduleSent => '채팅으로 전송됨';

  @override
  String get featuresView => '보기';

  @override
  String get featuresSendFailed => '전송하지 못했어요';

  @override
  String get featuresScheduleDeleteTitle => '이 작업을 삭제할까요?';

  @override
  String get featuresScheduleDeleteHint => '이후 실행이 중지되고 실행 기록이 삭제돼요. 원래 채팅은 영향을 받지 않아요.';

  @override
  String get featuresScheduleDeleted => '작업을 삭제했어요';

  @override
  String get featuresScheduleActive => '활성';

  @override
  String get featuresScheduleRun => '실행';

  @override
  String get featuresScheduleNextRun => '다음 실행';

  @override
  String get featuresScheduleLastRun => '마지막 실행';

  @override
  String get featuresScheduleRule => '규칙';

  @override
  String get featuresScheduleLinkedChat => '연결된 채팅';

  @override
  String get featuresScheduleChatDeleted => '삭제된 채팅';

  @override
  String get featuresScheduleEdit => '작업 편집';

  @override
  String get featuresScheduleRunNow => '지금 실행';

  @override
  String get featuresScheduleHistory => '실행 기록';

  @override
  String get featuresScheduleNeverRun => '아직 실행된 적이 없어요';

  @override
  String get featuresScheduleHistoryUnavailable => '기록을 볼 수 없어요';

  @override
  String get featuresScheduleHistoryReadFailed => '실행 기록을 불러오지 못했어요';

  @override
  String get featuresScheduleDelete => '작업 삭제';

  @override
  String featuresExportSavedTo(String path) {
    return '$path에 저장됨';
  }

  @override
  String get featuresExportTitle => '채팅 로그 내보내기';

  @override
  String get featuresExportSubtitle => '피드백이나 백업용 ZIP 파일로 묶어요';

  @override
  String get featuresExportUnavailable => '이 연결에서는 내보낼 수 없어요';

  @override
  String get featuresExportRemoteHint => 'DSH Remote 릴레이 연결에서는 로그를 가져올 수 없어요. 컴퓨터의 DSH Web에서 내보내 주세요.';

  @override
  String get featuresExportShareHint => '문제 제보에 첨부하거나 나에게 보낼 수 있어요';

  @override
  String get featuresExportSaveDownloads => '\'다운로드\'에 저장';

  @override
  String get featuresExportDownloadsHint => '다운로드/DSH-Go 폴더에 저장해요';

  @override
  String get featuresExportContents => '이 채팅과 서브 에이전트의 모든 기록과 첨부 파일 포함';

  @override
  String get featuresSkillUseHere => '이 채팅에서 사용';

  @override
  String get featuresSkillUseNew => '새 채팅에서 사용';

  @override
  String get featuresSkillsCallHint => '/스킬이름 입력으로 호출';

  @override
  String get featuresSkillsReadFailed => '스킬을 불러오지 못했어요';

  @override
  String get featuresSkillsEmpty => '이 채팅에는 아직 스킬이 없어요';

  @override
  String get featuresSkillsEmptyHint => '.dsh/skills 폴더에 넣은 스킬이 여기에 표시돼요';

  @override
  String get featuresSkillsSourceHint => '프로젝트 및 ~/.dsh의 skills 디렉터리에서 불러와요';

  @override
  String featuresSkillUsage(String usage) {
    return '용도: $usage';
  }

  @override
  String get featuresSkillManual => '수동 전용';

  @override
  String featuresArtifactsSemantic(int count) {
    return '생성된 파일 총 $count개, 모두 보기';
  }

  @override
  String get featuresArtifactsTitle => '생성된 파일';

  @override
  String featuresArtifactsAllCount(int count) {
    return '전체 $count개';
  }

  @override
  String featuresArtifactsCount(int count) {
    return '$count개';
  }

  @override
  String get featuresArtifactsNoFiles => '아직 파일이 없어요';

  @override
  String featuresArtifactsTotal(int count) {
    return '파일 $count개 · 전달됨 및 생성됨';
  }

  @override
  String get featuresArtifactsEmpty => '아직 생성된 파일이 없어요';

  @override
  String get featuresArtifactsEmptyHint => 'AI가 전달하거나 생성한 파일이 여기에 표시돼요';

  @override
  String get featuresListSeparator => ', ';

  @override
  String featuresErrorReason(String title, String reason) {
    return '$title: $reason';
  }

  @override
  String featuresYearDate(int year, String date) {
    return '$year년 $date';
  }

  @override
  String featuresDateWeekdayTime(String date, String week, String time) {
    return '$date ($week) $time';
  }

  @override
  String featuresDateWeekday(String date, String day) {
    return '$date ($day)';
  }

  @override
  String featuresOnceDescription(String rule, String date, String time) {
    return '$rule · $date $time';
  }

  @override
  String featuresCronMonthSuffix(String months) {
    return ' ($months)';
  }

  @override
  String featuresRuleIntervalSeconds(int count) {
    return '$count초마다';
  }

  @override
  String featuresRuleIntervalMinutes(int count) {
    return '$count분마다';
  }

  @override
  String featuresRuleIntervalHours(int count) {
    return '$count시간마다';
  }

  @override
  String featuresSchedulesActiveCount(int count) {
    return '활성 $count';
  }

  @override
  String featuresSchedulesEndedCount(int count) {
    return '종료됨 $count';
  }

  @override
  String featuresScheduleRetention(int days, int count) {
    return '최근 $days일, 최대 $count건 보관';
  }

  @override
  String featuresScheduleRetentionUnknown(int days) {
    return '최근 $days일, 최대 —건 보관';
  }

  @override
  String featuresArtifactsDeliveredTurn(int turn) {
    return '$turn턴 · 전달됨';
  }

  @override
  String featuresArtifactsGeneratedTurn(int turn) {
    return '$turn턴 · 생성됨';
  }

  @override
  String featuresPresetCreateRequest(String name, String id, String directory) {
    return '새 에이전트 프리셋 \'$name\' ($id)을(를) 만들어 주세요. 워크스페이스에 아래 두 파일을 내용 그대로 작성한 뒤 plugin_manager의 install_bundle로 `$directory` 디렉터리를 설치해 주세요. 이 작업만 수행해 주세요.\n\n';
  }

  @override
  String featuresPresetUpdateRequest(String name, String id, String replacing, String directory) {
    return '에이전트 프리셋 \'$name\' ($id)을(를) 업데이트해 주세요. 워크스페이스에 아래 두 파일을 내용 그대로 작성한 뒤 plugin_manager로 번들 `$replacing`을(를) 먼저 제거하고 install_bundle로 `$directory` 디렉터리를 설치해 주세요. 이 작업만 수행해 주세요.\n\n';
  }

  @override
  String featuresZoneThisPhone(String city) {
    return '$city · 이 기기';
  }

  @override
  String get featuresPermissionResetHint => '새 채팅의 기본 권한이 더 이상 유효하지 않아요';

  @override
  String get featuresPermissionResetDefault => '기본값 복원';

  @override
  String get feelSection => '소리 및 햅틱';

  @override
  String get feelHaptics => '햅틱 피드백';

  @override
  String get feelHapticsHint => '누르거나 전환할 때 가볍게 진동해요. 완료, 확인 대기, 질문, 오류마다 각기 다른 리듬으로 알려줘요';

  @override
  String get feelStreamHaptics => '응답 출력 시 미세 진동';

  @override
  String get feelStreamHapticsHint => '응답이 나올 때 흐름에 맞춰 진동해요. 글자는 가볍게, 새 문단은 조금 더 선명하게, 코드는 또렷하게, 도구 시작과 반환마다 한 번씩 울려요';

  @override
  String get feelStreamHapticsCoarse => '이 기기의 진동 모터는 연속된 미세 진동이 뭉개질 수 있어 누르기, 전환, 완료 진동만 유지해요';

  @override
  String get feelSounds => '인터페이스 효과음';

  @override
  String get feelSoundsHint =>
      '전송, 응답 완료/중지, 확인 대기, 질문, 오류, 스위치 전환, 길게 누르기, 음성 전환, 모드 전환 시 짧은 효과음을 재생해요. 미디어 음량을 따르며 앱에서 음량 버튼으로 조절할 수 있고, 무음/진동 모드에서는 울리지 않아요';

  @override
  String get feelSoundsHintIos =>
      '전송, 응답 완료/중지, 확인 대기, 질문, 오류, 스위치 전환, 길게 누르기, 음성 전환, 모드 전환 시 짧은 효과음을 재생해요. 벨소리 음량을 따르며 무음 모드에서는 울리지 않아요';

  @override
  String get feelLaunchSound => '시작음';

  @override
  String get feelLaunchSoundHint => '앱을 열 때 시작 화면과 함께 짧은 효과음을 재생해요';

  @override
  String get searchKwFeelHaptics => '진동,햅틱,촉각,모터,피드백,haptic,vibration';

  @override
  String get searchKwFeelSounds => '소리,효과음,알림음,완료음,무음,음량,미디어 음량,벨소리,sound,audio';

  @override
  String get searchKwFeelLaunchSound => '시작음,실행음,시작 효과음,스플래시,launch sound';

  @override
  String get fileImageName => '이미지';

  @override
  String get fileSharedText => '공유된 텍스트.txt';

  @override
  String get fileChatFallback => '채팅';

  @override
  String get fileUploadToHost => '컴퓨터로 파일 전송';

  @override
  String get fileUploadToHostHint => '컴퓨터의 이 채팅 워크스페이스로 압축 없이 원본 그대로 보내요';

  @override
  String fileUploadProgress(int done, int total, String name) {
    return '전송 중 $done/$total: $name';
  }

  @override
  String fileUploadDone(String names) {
    return '컴퓨터로 전송 완료: $names';
  }

  @override
  String get fileUploadFailed => '컴퓨터로 전송하지 못했어요';

  @override
  String get fileSharingTitle => 'Ubuntu 디렉터리 공유';

  @override
  String get fileSharingWorkspaceTitle => '워크스페이스 공유 열기';

  @override
  String get fileSharingWorkspaceHint => '외부 파일 관리자나 다른 앱이 /root/workspace를 읽고 쓸 수 있게 허용해요(엔진 실행 중 동시 접근 지원).';

  @override
  String get fileSharingWorkspaceActive => '활성화됨: SAF를 지원하는 외부 앱에서 /root/workspace를 읽고 쓸 수 있어요.';

  @override
  String get fileSharingRootMaintenanceTitle => 'Ubuntu 루트 디렉터리 (유지보수 모드)';

  @override
  String get fileSharingRootMaintenanceHint =>
      '고급/주의: 엔진을 중지하고 시작을 잠가 외부 파일 관리자가 전체 rootfs의 시스템 라이브러리나 설정을 복구할 수 있게 해요.';

  @override
  String get fileSharingRootMaintenanceActive => '유지보수 모드 켜짐: 엔진 시작이 잠겨 있어요. 작업을 마치면 바로 꺼 주세요.';

  @override
  String get fileSharingOpenFilesTitle => '파일 관리자에서 보기';

  @override
  String get fileSharingOpenFilesHint => 'Android 저장소 액세스 프레임워크(SAF)로만 열리며, 컴퓨터 USB(MTP) 연결에서는 표시되지 않아요.';

  @override
  String get fileSharingWorking => '처리 중…';

  @override
  String get fileSharingEnableRootTitle => 'Ubuntu 루트 디렉터리 유지보수 모드를 켤까요?';

  @override
  String get fileSharingEnableRootBody =>
      '켜면 Ubuntu와 DSH 엔진을 완전히 중지하고, 외부에서 시스템 파일을 수정할 때 충돌하지 않도록 엔진 시작을 잠가요.\n\n전체 rootfs(시스템 라이브러리, 스크립트, 설정 폴더 포함)가 승인한 SAF 파일 관리자에 읽기/쓰기로 열려요. 복구나 파일 교체를 마치면 바로 유지보수 모드를 꺼서 엔진을 다시 시작할 수 있게 해 주세요.';

  @override
  String get fileSharingEnableRootConfirm => '엔진 중지 및 모드 켜기';

  @override
  String get fileSharingDisableRootTitle => '유지보수 모드 끄기 및 시작 복구';

  @override
  String get fileSharingBannerTitle => 'Ubuntu 루트 디렉터리 유지보수 모드가 켜져 있어요';

  @override
  String get fileSharingBannerBody => '엔진 시작이 잠겨 있으며 외부 파일 관리자가 rootfs에 접근할 수 있어요. 복구가 끝나면 유지보수 모드를 꺼 주세요.';

  @override
  String get fileSharingBannerOpen => '마운트 안내';

  @override
  String get fileSharingBannerExitAndStart => '종료하고 엔진 시작';

  @override
  String get fileSharingBannerExitOnly => '유지보수 모드만 끄기';

  @override
  String get fileSharingMountGuideTitle => 'DSH Go 디렉터리 마운트 방법';

  @override
  String get fileSharingMountGuideBody =>
      '현재 기기에서 기본 파일 선택기(DocumentsUI)를 제공하지 않아요(일부 커스텀 Android 기기에서 흔함). SAF를 지원하는 외부 파일 관리자에서 직접 마운트해 주세요.\n\n1. MT Manager 또는 Material Files 열기\n2. 사이드바에서 \'로컬 저장소 추가\' / \'저장소 액세스 프레임워크\' 선택\n3. 목록에서 \'DSH Go\' 워크스페이스 또는 rootfs 항목을 선택해 권한 허용\n\n참고: USB(MTP)로 컴퓨터에 연결해도 이 폴더는 표시되지 않으며, 위 스위치를 끄면 저장된 북마크 권한이 즉시 해제돼요.';

  @override
  String get fileSharingMountGuideEnableFirst =>
      '먼저 \'워크스페이스 공유 열기\' 또는 \'Ubuntu 루트 디렉터리 (유지보수 모드)\'를 켠 뒤 외부 파일 관리자에서 마운트해 주세요.';

  @override
  String get fileSharingFailureAction => '루트 유지보수 모드';

  @override
  String get fileSharingEngineLocked => '루트 유지보수 모드 켜짐(시작 잠김)';

  @override
  String get fileSharingUnavailable => '현재 버전에서는 Ubuntu 디렉터리 공유를 지원하지 않아요. 앱을 업데이트해 주세요.';

  @override
  String get fileSharingSaveFailed => '공유 설정을 저장하지 못했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get fileSharingErrorLocked => '루트 유지보수 모드가 켜져 있어요. 먼저 유지보수 모드를 끈 뒤 엔진을 시작해 주세요.';

  @override
  String get fileSharingErrorFailed => '작업을 완료하지 못했어요. 엔진 상태와 로그를 확인해 주세요.';

  @override
  String get harmonyUnknownResults => '도구 호출이 중단되어 결과를 알 수 없어요(이미 실행되었을 수 있어요). 먼저 이를 확인해야 이 대화에서 도구를 계속 호출할 수 있어요.';

  @override
  String get harmonyUnknownResultsReview => '확인';

  @override
  String get harmonyUnknownResultsTitle => '결과를 알 수 없는 도구 호출';

  @override
  String harmonyUnknownResultsBody(String tools) {
    return '$tools\n\n결과를 기다리는 중 앱이 중단되어 위 작업이 이미 실행되었을 수 있어요. 먼저 확인해 주세요(예: 파일이 변경되었는지 여부).\n\n계속 진행해도 이 호출들을 다시 실행하거나 성공으로 기록하지 않아요.';
  }

  @override
  String get harmonyUnknownResultsContinue => '이 대화 계속하기';

  @override
  String get harmonyUnknownResultsChanged => '상황이 변경되었어요. 다시 확인해 주세요.';

  @override
  String get harmonyUnknownResultsFailed => '확인에 실패했어요. 다시 시도해 주세요.';

  @override
  String get harmonyCallsNotRecorded => '로컬 엔진이 도구 상태를 기록할 수 없어 도구 호출이 일시 중지되었어요. 엔진을 재시작한 뒤 다시 시도해 주세요.';

  @override
  String get harmonyAccessSubtitle => '각 기능에 필요한 HarmonyOS 시스템 권한';

  @override
  String get harmonyNotifyWhy => '앱이 실행 중일 때 답변이 끝나거나 확인이 필요하면 알려줘요';

  @override
  String get harmonyKwSystemAccess => '권한 목록,권한,승인,마이크,알림 권한,답변 알림,음성 입력,권한 허용';

  @override
  String get harmonyBackgroundSubtitle => '앱이 화면에서 벗어나면 로컬 채팅이 곧 일시 중지돼요';

  @override
  String get harmonyBackgroundAway => '화면에서 벗어났을 때';

  @override
  String get harmonyBackgroundLocal => '진행 중인 채팅은 잠시 실행된 뒤 앱과 함께 일시 중지되며(시간은 시스템에 따라 다름), 앱으로 돌아오면 가능한 한 이어서 실행해요';

  @override
  String get harmonyBackgroundRemoteTitle => '연결된 원격 호스트';

  @override
  String get harmonyBackgroundRemote => '원격 호스트의 답변은 영향받지 않고 계속 실행돼요';

  @override
  String get harmonyBackgroundLong => '긴 작업';

  @override
  String get harmonyBackgroundStay => '앱을 화면에 열어두기';

  @override
  String get harmonyBackgroundUseRemote => '또는 연결된 원격 호스트에서 실행하기';

  @override
  String get harmonyEngineBackgroundHint => '화면에서 벗어나면 로컬 엔진이 곧 일시 중지돼요';

  @override
  String get harmonyKwBackground => '백그라운드,백그라운드 유지,일시 중지,중단,강제 종료';

  @override
  String get harmonyPausedInBackground => '백그라운드에서 채팅이 일시 중지되었을 수 있어요';

  @override
  String get harmonyAlertsRequirement => '앱이 실행 중일 때만 알림을 보낼 수 있어요. 백그라운드로 전환되면 시스템이 곧 일시 중지하므로 그동안 알림을 받을 수 없어요';

  @override
  String get harmonyLiveUnavailable => '이 버전에서는 진행 상황 알림을 지원하지 않아요';

  @override
  String get harmonySchedulesLocal => '로컬 예약 작업은 앱이 실행 중일 때만 동작하며, 앱이 일시 중지된 동안에는 실행되지 않아요';

  @override
  String get harmonyPageUnavailable => '이 버전에서는 이 페이지를 사용할 수 없어요';

  @override
  String get harmonyNotificationSettingsFailed => '시스템 설정을 열지 못했어요. \'설정 → 알림 및 상태 표시줄 → DSH Go\'에서 켜주세요.';

  @override
  String get harmonySearchUnavailable => '이 버전에서는 이 기능을 사용할 수 없어요';

  @override
  String get harmonyCredentialsSection => '키';

  @override
  String get harmonyCredentialsUnreadable => '저장된 키를 읽을 수 없어요';

  @override
  String get harmonyCredentialsUnreadableHint => '저장된 키를 읽을 수 없어요. \'설정 → 개인정보 및 공유\'에서 지운 뒤 다시 시도해 주세요.';

  @override
  String get harmonyCredentialsClear => '저장된 키 지우기';

  @override
  String get harmonyCredentialsClearBody =>
      '다시 시도해도 복구할 수 없어 초기화해야 해요.\n\n이 기기에 저장된 API 키, DSH Remote 로그인, SSH 비밀번호/개인 키, 포럼 로그인 정보가 삭제돼요(다시 입력하거나 로그인해야 해요). 이미 공유한 링크는 유지되지만 이 기기에서는 더 이상 삭제할 수 없어요. 채팅과 호스트 목록은 유지되며, 이 작업은 되돌릴 수 없어요.';

  @override
  String get harmonyCredentialsClearAction => '키 지우기';

  @override
  String get harmonyCredentialsCleared => '지웠어요. 다시 입력하거나 로그인해 주세요.';

  @override
  String get harmonyCredentialsClearFailed => '지우지 못했어요. 다시 시도해 주세요.';

  @override
  String get harmonyIconChangeFailed => '변경하지 못했어요. 사용자 지정 테마나 앱 트윈 사용 중에는 홈 화면 아이콘을 바꿀 수 없어요.';

  @override
  String get harmonyEngineUnclean => '정상 종료되지 않음';

  @override
  String get harmonyFailureUnclean => '엔진이 정상적으로 종료되지 않았어요';

  @override
  String get harmonyFailureUncleanHint => '시스템이 회수했거나 수동으로 닫았거나 엔진 오류가 발생했을 수 있으며, 정확한 원인은 알 수 없어요.';

  @override
  String get harmonyFailureHeld => '연속 오류가 여러 번 발생해 자동 시작을 일시 중지했어요. 수동으로 다시 시도하거나 다른 방식으로 시작해 보세요.';

  @override
  String get harmonyResetKept => '호스트 목록, 앱 설정, 저장된 키는 영향을 받지 않아요. 확인하면 앱이 다시 열리며 시작 시 초기화가 완료돼요.';

  @override
  String get harmonyResetReopening => '초기화가 예약되었어요. 앱을 다시 여는 중이에요';

  @override
  String get harmonyResetCommittedTitle => '앱을 다시 열어야 해요';

  @override
  String get harmonyResetCommittedBody => '초기화가 등록되었으며 다음에 앱을 열 때 완료돼요. 지금 바로 다시 열거나 나중에 직접 다시 열어주세요.';

  @override
  String get harmonyResetUnknownTitle => '초기화 예약 여부를 확인할 수 없어요';

  @override
  String get harmonyResetUnknownBody => '앱을 다시 열어주세요. 예약되었다면 자동으로 초기화되고, 아니라면 채팅과 파일이 그대로 유지돼요.';

  @override
  String get harmonyResetNotCommittedTitle => '초기화되지 않았어요';

  @override
  String get harmonyResetNotCommittedBody => '채팅과 파일은 그대로 있어요. 엔진이 중지되었으며 앱을 다시 열면 복구돼요.';

  @override
  String get harmonyResetInstalling => '런타임을 설치하고 있어요. 설치가 끝나면 다시 시도해 주세요';

  @override
  String get harmonyResetOlderPendingTitle => '대기 중인 초기화가 이미 있어요';

  @override
  String get harmonyResetOlderPendingBody => '앱을 다시 열어 먼저 완료해 주세요. 이번에 선택한 내용은 적용되지 않았어요.';

  @override
  String get harmonyReopenApp => '다시 열기';

  @override
  String get harmonyResetPendingTitle => '초기화가 아직 완료되지 않았어요';

  @override
  String get harmonyResetPendingBody => '앱을 다시 열어 계속 진행해 주세요. 그전까지 로컬 엔진은 시작되지 않아요.';

  @override
  String get harmonyResetFinishing => '초기화를 완료하는 중이에요';

  @override
  String get harmonyResetDone => '런타임이 초기화되었어요';

  @override
  String get harmonyResetMaybeDone => '앱을 다시 열었어요. 이전 채팅이 그대로 남아 있다면 초기화가 적용되지 않은 것이니 다시 시도해 주세요.';

  @override
  String get harmonyUninstallHint => '압축 해제된 런타임과 로컬 데이터를 삭제해요';

  @override
  String get harmonyUninstallBody =>
      '로컬 채팅, 워크스페이스, 플러그인, 설정, UI 구성 및 스킬도 함께 삭제된 뒤 앱이 다시 열려요.\n\n앱 패키지에 기본 포함된 런타임은 그대로 남으며, 앱을 삭제해야 공간이 확보돼요.';

  @override
  String get harmonyKwEngineUninstall => '제거,런타임 삭제,로컬 데이터 정리,초기화';

  @override
  String get harmonyUpdateNoticeTitle => '릴리스 페이지에서 받는 방법 확인';

  @override
  String get harmonyUpdateNoticeText => 'HarmonyOS 버전은 앱 내 업데이트를 지원하지 않아요. 릴리스 페이지에 아직 HarmonyOS 패키지가 없을 수 있어요.';

  @override
  String get harmonyUpdateNoticeNoPage => '이 버전에는 아직 다운로드 페이지가 없어요. 나중에 다시 확인해 주세요.';

  @override
  String get harmonyLiveTitle => '진행 상황 알림';

  @override
  String get harmonyLiveSwitch => '진행 상황 알림 표시';

  @override
  String get harmonyLiveSubtitle => '채팅이 진행되는 동안 알림창에 상태 알림을 하나 표시해요';

  @override
  String get harmonyLiveFooter => '일반 알림이며, 앱이 시스템에 의해 일시 중지되면 더 이상 업데이트되지 않아요.';

  @override
  String get harmonyLockScreenPrivacy => '잠금 화면 표시 내용은 시스템 설정에서 제어해요(\'설정 › 알림 및 상태 표시줄 › 잠금 화면 알림\').';

  @override
  String get harmonyLiveBlockedTitle => '시스템에서 진행 상황 알림이 허용되지 않았어요';

  @override
  String get harmonyLiveBlockedText => '시스템 설정에서 DSH Go 알림을 켜주세요';

  @override
  String get harmonyAlertsOffTitle => '리마인더 알림 꺼짐';

  @override
  String get harmonyAlertsOffText => '답변이 끝나거나 확인이 필요할 때 알림이 오지 않아요';

  @override
  String get harmonyEnableBanner => '배너 알림은 기본적으로 꺼져 있어요. 팝업으로 보려면 \'배너 알림\'을 켜주세요';

  @override
  String get harmonyKwNotifyLive => '진행 상황 알림,알림창 진행률,상태 표시줄 진행률';

  @override
  String get harmonyTerminalNoPty => '이 엔진에는 대화형 터미널이 없어요. SSH 호스트에 연결해 사용할 수 있어요';

  @override
  String get harmonyTerminalSupportedHosts => 'SSH 호스트에서 사용 가능';

  @override
  String get harmonyPluginRemoveRefused => '이 엔진에서는 플러그인을 제거할 수 없어요';

  @override
  String get harmonyPluginRefusedHint => '기본 포함 플러그인을 켜거나 끄거나, 컴퓨터에 연결해 플러그인을 관리할 수 있어요';

  @override
  String get harmonyVoiceLocalLine => 'HarmonyOS 로컬 환경에는 음성 모델이 없어요';

  @override
  String get harmonyPasswordStorageHelp => '이 기기에만 저장되며 시스템 키 저장소로 암호화돼요';

  @override
  String get harmonyKeyStorageHelp => '이 기기에만 저장되며 시스템 키 저장소로 암호화돼요. Ed25519, RSA, ECDSA를 지원해요';

  @override
  String get harmonyUsageNotSent => 'HarmonyOS 버전에서는 현재 사용 통계를 전송하지 않아요';

  @override
  String get harmonyVoiceSystemHint => '시스템 음성 인식을 사용해요';

  @override
  String get harmonyVoiceSystemHintChinese => '시스템 음성 인식을 사용해요(중국어만 인식)';

  @override
  String get harmonyVoiceAutoHint => 'DeepSeek 계정이나 API 키가 있으면 DeepSeek을 사용하고, 없으면 시스템 음성 인식을 사용해요';

  @override
  String get harmonyVoiceSystemUnavailable => '시스템 음성 인식을 사용할 수 없어요';

  @override
  String get harmonyNetworkRelayOnly => '현재 버전은 Relay 중계를 사용하며 전 구간 종단간 암호화돼요.';

  @override
  String get harmonyNetworkFallbackRelayOnly => '현재 버전은 Relay 중계만 사용해요';

  @override
  String get harmonySetupStay => '설치하는 동안 이 화면에 머물러 주세요';

  @override
  String get harmonyLaunchEmbedded => '앱 내 실행';

  @override
  String get harmonyLaunchNodeExited => '엔진이 종료되었어요';

  @override
  String get harmonyKwAccent => '색상,테마 색상,강조 색상,팔레트';

  @override
  String get harmonyKwPets => '펫,데스크톱 펫,고래,컴패니언';

  @override
  String get harmonyKwVoice => '음성 인식,마이크,받아쓰기,말하기,음성';

  @override
  String get harmonyBackgroundSubtitleLong => '앱이 화면에서 벗어나도 진행 중인 채팅을 가능한 한 계속 실행해요';

  @override
  String get harmonyBackgroundLocalLong =>
      '시스템 장기 실행 작업을 요청해 채팅이 백그라운드에서 계속 실행되도록 해요(알림창에 표시돼요).\n\n시스템이 거부하거나 회수하면 채팅이 일시 중지되며, 앱으로 돌아오면 가능한 한 이어서 실행해요';

  @override
  String get harmonyEngineBackgroundHintLong => '화면에서 벗어나도 진행 중인 채팅을 가능한 한 계속 실행해요';

  @override
  String get harmonyAlertsRequirementLong => '채팅이 백그라운드에서 계속 실행되는 동안 정상적으로 알림을 받을 수 있어요. 앱이 시스템에 의해 일시 중지되면 알림이 중단돼요';

  @override
  String get harmonySaveToFile => '파일로 저장';

  @override
  String get harmonySaveChooseLocation => '저장 위치 선택';

  @override
  String get harmonySaving => '저장하는 중…';

  @override
  String get harmonySaved => '저장됨';

  @override
  String get harmonyCommandExportDescription => '이 채팅의 전체 기록을 ZIP으로 묶어 공유하거나 파일로 저장해요';

  @override
  String get harmonySafeEnterTitle => '안전 모드로 시작할까요?';

  @override
  String get harmonySafeEnterBody => '앱 기본 구성으로 시작하며 직접 설치한 플러그인은 잠시 불러오지 않아요. 채팅과 기존 설정은 그대로 유지돼요.';

  @override
  String get harmonySafeReopenNote => '진행 중인 답변이 중단되고 앱이 다시 열려요.';

  @override
  String get harmonyRestoredReopening => '마지막 정상 구성을 복원했어요. 앱을 다시 여는 중이에요';

  @override
  String harmonySafeRepairPrompt(String what) {
    return '내 DSH 정상 모드에 문제가 생겼어요($what). 지금은 안전 모드이며 앱 기본 구성을 사용 중이고, 원래 설정은 그대로 있어요. 원인을 찾아주고, 수정하기 전에 무엇을 바꿀지 먼저 알려주세요.';
  }

  @override
  String get harmonyRemindersTitle => '알람 및 타이머';

  @override
  String get harmonyRemindersCanHint => '지정된 시간이 되면 엔진을 깨우지 않고 시스템이 직접 알려줘요. 시스템이 거부하면 AI가 알려줘요';

  @override
  String get harmonyRemindersNoBuild => '이 버전에는 시스템 알림 기능이 활성화되어 있지 않아요';

  @override
  String get harmonyRemindersNoDevice => '이 기기에는 시스템 알림 기능이 없어요';

  @override
  String get harmonyReminderSet => '알림 설정됨';

  @override
  String get harmonyReminderRefused => '시스템이 알림을 거부해 설정되지 않았어요(한도 초과이거나 이 버전에서 지원되지 않을 수 있어요).';

  @override
  String get harmonyPluginVoiceUnavailable => '이 기기에서는 음성 입력을 들을 수 없어요';

  @override
  String get hiveTitle => '하이브';

  @override
  String get hiveSubtitle => '에이전트들이 어디서 무엇을 하는지 보고, 여럿을 모아 함께 작업해요';

  @override
  String get hiveYou => '나';

  @override
  String get hiveOnline => '온라인';

  @override
  String get hiveBusy => '작업 중';

  @override
  String get hiveIdle => '대기 중';

  @override
  String get hiveWaitsForYou => '확인 대기';

  @override
  String hiveCounts(int devices, int agents, int busy) {
    return '기기 $devices대 · 에이전트 $agents개 · $busy개 작업 중';
  }

  @override
  String hiveCountsQuiet(int devices, int agents) {
    return '기기 $devices대 · 에이전트 $agents개';
  }

  @override
  String get hiveLastHour => '최근 1시간';

  @override
  String hiveBackToNow(String time) {
    return '$time · 현재로 돌아가기';
  }

  @override
  String get hiveJustNow => '방금';

  @override
  String hiveSecondsAgo(int count) {
    return '$count초 전';
  }

  @override
  String hiveMinutesAgo(int count) {
    return '$count분 전';
  }

  @override
  String hiveHoursAgo(int count) {
    return '$count시간 전';
  }

  @override
  String hiveDaysAgo(int count) {
    return '$count일 전';
  }

  @override
  String hiveClaimed(String task) {
    return '\'$task\' 맡았어요';
  }

  @override
  String hiveFinished(String task) {
    return '\'$task\' 끝냈어요';
  }

  @override
  String hiveGaveBack(String task) {
    return '\'$task\' 내려놓았어요';
  }

  @override
  String hiveAsksYou(String question) {
    return '물어봐요: $question';
  }

  @override
  String hiveWaitsOn(String task) {
    return '확인 대기: $task';
  }

  @override
  String hiveDoing(String agent, String task) {
    return '$agent: $task';
  }

  @override
  String get hiveAllDone => '모두 완료됐어요';

  @override
  String get hiveNobodyYet => '담당자 대기';

  @override
  String get hiveStopped => '중지됨';

  @override
  String hiveNoTasks(String agent) {
    return '$agent: 역할을 나누고 있어요';
  }

  @override
  String get hiveNewRoom => '새 룸 만들기';

  @override
  String get hiveNewRoomHint => '어떤 결과를 만들고 싶나요?';

  @override
  String get hiveNewRoomWho => '참여할 에이전트';

  @override
  String get hiveNewRoomWhere => '작업할 폴더';

  @override
  String get hiveNewRoomHome => '홈 폴더';

  @override
  String get hiveNewRoomStart => '시작';

  @override
  String get hiveEmptyTitle => '아직 함께 진행한 작업이 없어요';

  @override
  String get hiveEmptyText => '에이전트 여럿을 룸에 모으고 원하는 결과를 알려주면 스스로 역할을 나눠 진행해요.';

  @override
  String get hiveNoAgents => '아직 에이전트가 없어요';

  @override
  String get hiveNoAgentsText => '컴퓨터를 연결하거나 설정에서 에이전트를 설치하면 여기에 나타나요.';

  @override
  String hiveSayTo(String name) {
    return '$name에게 말하기…';
  }

  @override
  String get hiveEverybody => '모두';

  @override
  String get hiveOpenChat => '채팅 열기';

  @override
  String get hiveNewChatWith => '새 채팅';

  @override
  String get hiveFilesAdd => '이미지 또는 파일 추가';

  @override
  String get hiveFilesPictures => '이미지';

  @override
  String get hiveFilesFiles => '파일';

  @override
  String hiveFilesTooMany(int count) {
    return '한 번에 최대 $count개까지 첨부할 수 있어요';
  }

  @override
  String hiveFilesTooBig(String size) {
    return '$size 초과 파일은 제외됐어요';
  }

  @override
  String get hiveFilesFailed => '읽지 못했어요';

  @override
  String hiveFilesRemove(String name) {
    return '$name 제거';
  }

  @override
  String get hiveFilesElsewhere => '다른 기기에 있어요';

  @override
  String get hiveFilesOnly => '첨부 파일 참조';

  @override
  String hiveRecipientKey(String name) {
    return '받는 대상: $name';
  }

  @override
  String get roomMembersTitle => '멤버';

  @override
  String get roomMemberAway => '연결 안 됨';

  @override
  String hiveOpenChatOf(String name) {
    return '$name 채팅 열기';
  }

  @override
  String get hiveAsksTitle => '확인 대기 중';

  @override
  String hiveAsksMore(int count) {
    return '$count건 더 있음';
  }

  @override
  String hiveAsksApproveAllOnce(int count) {
    return '이번에 모두 허용 ($count)';
  }

  @override
  String get hiveAskWantsLeave => '허용 요청';

  @override
  String get hiveAskAsksYou => '질문함';

  @override
  String get hiveAskAllow => '허용';

  @override
  String get hiveAskAlways => '항상 허용';

  @override
  String get hiveAskDeny => '거부';

  @override
  String hiveAskAllowForRoom(String name) {
    return '이 룸에서 $name 허용';
  }

  @override
  String get hiveAskRejectWithReason => '사유와 함께 거부';

  @override
  String get hiveAskRejectReasonHint => '거부 사유 입력…';

  @override
  String get hiveAskOwnWords => '직접 답변 입력…';

  @override
  String get hiveAskFailed => '전달하지 못했어요. 다시 시도해 주세요';

  @override
  String get hiveModeAsk => '매번 확인';

  @override
  String get hiveModeAuto => '자동 편집';

  @override
  String get hiveModePlan => '계획';

  @override
  String get hiveModeReadOnly => '읽기 전용';

  @override
  String get hiveModeBypass => '모두 허용';

  @override
  String hiveModeSemantics(String name, String mode) {
    return '$name 권한: $mode';
  }

  @override
  String hiveSeatModeTitle(String name) {
    return '$name 권한';
  }

  @override
  String get hiveNewRoomPermissions => '멤버별 권한';

  @override
  String get hiveKeyTooltip => '하이브';

  @override
  String hiveKeyRoom(String room) {
    return '\'$room\' 룸으로 돌아가기';
  }

  @override
  String get hiveSend => '전송';

  @override
  String get hiveClose => '닫기';

  @override
  String hiveExchanged(int count) {
    return '메시지 $count개';
  }

  @override
  String get hiveThisDevice => '현재 기기';

  @override
  String get hiveConnected => '연결됨';

  @override
  String roomMembers(int agents) {
    return '에이전트 $agents개와 나';
  }

  @override
  String get roomBoard => '작업 보드';

  @override
  String roomProgress(int total, int done) {
    return '$total개 중 $done개 완료';
  }

  @override
  String get roomNobody => '담당자 없음';

  @override
  String get roomYourCall => '확인 필요';

  @override
  String roomTook(String agent, int minutes) {
    return '$agent · $minutes분 소요';
  }

  @override
  String get roomGiveTo => '담당 지정';

  @override
  String roomAddTo(String agent) {
    return '$agent에게 한마디 추가…';
  }

  @override
  String roomAbout(String task, String text) {
    return '\'$task\': $text';
  }

  @override
  String roomWhole(int count) {
    return '전체 보기 · $count자';
  }

  @override
  String get roomLess => '접기';

  @override
  String roomWorking(String agent, String task) {
    return '$agent: $task';
  }

  @override
  String get roomPaused => '모두 멈춰 있어요. 말을 걸면 이어서 진행해요';

  @override
  String get roomAddTask => '작업 추가';

  @override
  String get roomStopAll => '모두 중지';

  @override
  String get roomOther => '다른 내용…';

  @override
  String roomFailed(String reason) {
    return '전달하지 못했어요: $reason';
  }

  @override
  String roomWaitsFor(String task) {
    return '\'$task\' 완료 대기';
  }

  @override
  String hiveTrouble(String reason) {
    return '계속 진행하지 못했어요: $reason';
  }

  @override
  String get hiveAfresh => '기존 대화를 열지 못해 새 대화에서 이어서 진행해요';

  @override
  String get roomNewTask => '어떤 작업을 할까요?';

  @override
  String roomHeldUp(String agent) {
    return '$agent: 작업 승인을 기다리고 있어요';
  }

  @override
  String hiveStuck(String task) {
    return '\'$task\'에서 멈춤';
  }

  @override
  String roomStuck(String task) {
    return '\'$task\'에서 멈춰 있어요. 말을 걸면 이어서 진행해요';
  }

  @override
  String hiveStill(int minutes) {
    return '$minutes분째 응답 없음';
  }

  @override
  String hiveStillWho(String agent, int minutes) {
    return '$agent: $minutes분째 응답이 없어요';
  }

  @override
  String get hiveHow => '진행 방식';

  @override
  String get hiveHowSplit => '역할 분담';

  @override
  String get hiveHowSplitAbout => '작업을 나눠 각자 맡아 진행';

  @override
  String get hiveHowEach => '각자 독립 수행';

  @override
  String get hiveHowEachAbout => '각자 답한 뒤 하나의 결론으로 종합';

  @override
  String hiveNewRoomSplit(String agent) {
    return '$agent(이)가 먼저 작업을 나누고 나머지가 맡아 진행해요. 권한은 멤버별로 설정할 수 있고 룸에 들어간 뒤에도 언제든 바꿀 수 있어요.';
  }

  @override
  String get hiveNewRoomFirst => '시작 담당';

  @override
  String hiveNewRoomSplitWith(String agent, String others) {
    return '$agent(이)가 먼저 작업을 나누는 동안 $others(은)는 상황을 파악하고, 나머지가 남은 작업을 맡아요. 권한은 멤버별로 설정할 수 있고 룸에 들어간 뒤에도 언제든 바꿀 수 있어요.';
  }

  @override
  String hiveNewRoomEach(String agent) {
    return '서로의 답변을 보지 않고 진행하며, 모두 끝나면 $agent(이)가 하나의 결론으로 종합해요. 권한은 멤버별로 설정할 수 있어요.';
  }

  @override
  String get hiveNewRoomElsewhere => '다른 기기에서는 같은 이름의 폴더를 쓰고, 없으면 홈 폴더를 사용해요';

  @override
  String get hiveAcross => '다른 기기와 연동';

  @override
  String get hiveAcrossAbout => '이 기기를 거쳐 서로 질문하고 같은 룸에 참여해요';

  @override
  String roomAway(String agents) {
    return '연결되지 않은 기기: $agents. 다시 연결되면 이어서 진행해요';
  }

  @override
  String get hiveLook => '다른 에이전트에게 검토 요청';

  @override
  String get hiveLookHint => '독립적으로 살펴본 뒤 의견을 여기로 가져와요';

  @override
  String get hiveLookFocus => '중점적으로 볼 부분이 있나요? (비워 두어도 돼요)';

  @override
  String get hiveLookGo => '검토 요청';

  @override
  String hiveLookAsk(String agents) {
    return '$agents에게 방금 한 작업을 독립적으로 검토해 달라고 요청해 주세요. 어떤 의견을 냈는지, 어느 부분에 동의하고 무엇을 수정했는지 알려 주세요.';
  }

  @override
  String hiveLookAskFocus(String agents, String focus) {
    return '$agents에게 방금 한 작업을 독립적으로 검토해 달라고 요청해 주세요. 특히 다음 부분을 중점적으로 봐 주세요: $focus. 어떤 의견을 냈는지, 어느 부분에 동의하고 무엇을 수정했는지 알려 주세요.';
  }

  @override
  String hiveViewOf(String agent) {
    return '$agent 의견';
  }

  @override
  String hiveThinking(String agents) {
    return '$agents: 생각 중';
  }

  @override
  String get roomSee => '살펴보기';

  @override
  String get roomSideOpen => '룸 상세';

  @override
  String roomSideStarted(String ago) {
    return '$ago 시작';
  }

  @override
  String get roomSideTasks => '작업';

  @override
  String get roomSideSaid => '메시지';

  @override
  String get roomSideTime => '소요 시간';

  @override
  String roomSpanMinutes(int minutes) {
    return '$minutes분';
  }

  @override
  String roomSpanHours(int hours, int minutes) {
    return '$hours시간 $minutes분';
  }

  @override
  String roomSideSayTo(String agent) {
    return '$agent에게 말하기';
  }

  @override
  String get roomSideFiles => '이미지 및 파일';

  @override
  String get roomSideFolder => '작업 폴더';

  @override
  String get roomSideCopyFolder => '작업 폴더 복사';

  @override
  String get roomLiveThinking => '생각 중…';

  @override
  String roomLiveBefore(String what) {
    return '직전 작업: $what';
  }

  @override
  String get roomMade => '결과물';

  @override
  String get roomMadeGone => '파일이 사라졌거나 용량이 너무 커서 여기에서 볼 수 없어요';

  @override
  String get roomMadeNoPreview => '이 형식의 파일은 여기에서 미리 볼 수 없어요';

  @override
  String get hiveNowTitle => '진행 중';

  @override
  String hiveLastHourCount(int count) {
    return '활동 $count건';
  }

  @override
  String get roomDigestProgress => '진행 상황';

  @override
  String get roomDigestStuck => '막힘';

  @override
  String get roomDigestYours => '내 확인';

  @override
  String get roomDigestNothing => '아직 완료된 작업이 없어요';

  @override
  String roomDigestSilent(String agent, String task, int minutes) {
    return '$agent: \'$task\' 작업에서 $minutes분째 응답이 없어요';
  }

  @override
  String roomDigestWaits(String task, String other) {
    return '\'$task\' 작업이 \'$other\' 완료를 기다리고 있어요';
  }

  @override
  String get roomChronicleTitle => '타임라인';

  @override
  String roomChronicleGap(String span) {
    return '$span 대기';
  }

  @override
  String roomChronicleSteps(int count) {
    return '$count단계 진행';
  }

  @override
  String roomChronicleSaid(int count) {
    return '메시지 $count개';
  }

  @override
  String roomChronicleMore(int count) {
    return '이전 항목 $count건';
  }

  @override
  String hiveMsgInRoomToYou(String room) {
    return '\'$room\' 룸에서 나에게 보냄';
  }

  @override
  String hiveMsgInRoomToAll(String room) {
    return '\'$room\' 룸에서 모두에게 보냄';
  }

  @override
  String hiveMsgOpenedRoom(String room) {
    return '\'$room\' 룸 시작';
  }

  @override
  String hiveMsgEachAlone(String room) {
    return '\'$room\' 룸에서 각자 독립 수행';
  }

  @override
  String hiveMsgAssignedInRoom(String room) {
    return '\'$room\' 룸에서 작업 배정';
  }

  @override
  String hiveMsgAnsweredInRoom(String room) {
    return '\'$room\' 룸에서 답변';
  }

  @override
  String get hiveMsgTookOver => '인수함';

  @override
  String get hiveMsgCompletedTask => '완료함';

  @override
  String get hiveMsgTaskOffer => '새 작업';

  @override
  String get hiveMsgTaskAssigned => '작업 배정';

  @override
  String get hiveMsgTaskReminder => '작업 이어가기';

  @override
  String get hiveMsgTaskRefusedNote => '이전 작업이 허용되지 않았어요. 다른 방법을 시도하거나 확인을 요청해 주세요';

  @override
  String get hiveMsgSynthesize => '종합 검토';

  @override
  String get hiveMsgFinalReview => '모두 완료 · 최종 검토';

  @override
  String get hiveMsgFinalReviewBody => '모든 작업이 완료됐어요. 전체적인 일관성을 확인하고 결과를 요약해 주세요.';

  @override
  String get hiveMsgNotice => '하이브 메시지';

  @override
  String get hiveMsgEmptyReply => '응답 내용 없이 마쳤어요';

  @override
  String hiveMsgContextTasks(int count) {
    return '작업 $count개';
  }

  @override
  String hiveMsgContextNews(int count) {
    return '활동 $count건';
  }

  @override
  String hiveMsgContextRoom(String room) {
    return '\'$room\' 룸';
  }

  @override
  String get hiveMsgTaskYours => '진행 중';

  @override
  String hiveMsgTaskDoneBy(String who) {
    return '$who 완료';
  }

  @override
  String hiveMsgTaskDoingBy(String who) {
    return '$who 진행 중';
  }

  @override
  String get hiveMsgSessionReset => '기존 세션을 복구하지 못해 새 세션에서 이어가요';

  @override
  String roomSeatActions(String name) {
    return '$name 관리';
  }

  @override
  String get roomManage => '룸 관리';

  @override
  String get roomSeatRename => '이름 변경';

  @override
  String roomSeatRenameTitle(String name) {
    return '$name 이름 변경';
  }

  @override
  String get roomSeatRenameHint => '새 이름 입력';

  @override
  String get roomSeatRenameCaption => '비워 두면 기본 이름으로 돌아가요. @멘션을 위해 공백은 피해주세요';

  @override
  String get roomSeatRebind => '새 세션으로 다시 연결';

  @override
  String get roomSeatRebindAbout => '이전 세션 연결을 해제하고 다음 메시지부터 새 세션으로 이어가요';

  @override
  String get roomSeatRebindAgent => '다른 에이전트로 변경';

  @override
  String get roomSeatRebindAgentAbout => '자리와 기록은 유지한 채 다른 온라인 에이전트에게 넘겨요';

  @override
  String get roomSeatRemove => '룸에서 제거';

  @override
  String roomSeatRemoveTitle(String name) {
    return '$name을(를) 제거할까요?';
  }

  @override
  String get roomSeatRemoveBody => '진행 중이던 작업은 다른 멤버가 맡을 수 있게 보드로 돌아가요. 이전 룸 대화 기록과 개별 채팅 내역은 그대로 유지돼요.';

  @override
  String get roomSeatRemoveConfirm => '제거';

  @override
  String get roomDelete => '룸 삭제';

  @override
  String roomDeleteTitle(String title) {
    return '\'$title\' 룸을 삭제할까요?';
  }

  @override
  String get roomDeleteBody =>
      '이 룸에서 진행 중인 작업을 멈추고 대화 로그, 작업 보드, 첨부 파일을 삭제해요. 각 에이전트의 개별 채팅 기록과 작업 공간 파일은 그대로 남아 있어요. 삭제 후에는 되돌릴 수 없어요.';

  @override
  String get roomDeleteConfirm => '룸 삭제';

  @override
  String get hivePairSshNode => '컴퓨터 노드로 페어링';

  @override
  String get hivePairSshNodeAbout => '이 호스트의 Agent 서비스와 직접 페어링해 SSH 없이도 기기 간 연동해요';

  @override
  String hivePairSshNodeDone(String name) {
    return '$name 페어링 완료';
  }

  @override
  String get hostDetailsConnectionType => '연결 방식';

  @override
  String get hostDetailsSshNetworkHint => 'SSH 터널을 통해 연결해요. 이 연결에서는 LAN / P2P 경로 검사나 지연 시간 측정을 지원하지 않아요.';

  @override
  String get hubSessionDetails => '채팅 상세';

  @override
  String get hubTerminal => '터미널';

  @override
  String get hubSessionNoTurns => '아직 완료된 턴이 없어요';

  @override
  String get hubSessionElapsed => '소요 시간';

  @override
  String get hubSessionSteps => '단계';

  @override
  String get hubSessionChangedFiles => '변경된 파일';

  @override
  String get hubSessionTrajectoryHint => '각 턴의 단계와 소요 시간이 여기에 표시돼요';

  @override
  String get hubSessionLoadEarlier => '이전 턴 불러오기';

  @override
  String get hubSessionShowInChat => '채팅에서 보기';

  @override
  String get hubSessionShowSteps => '단계 보기';

  @override
  String get hubSessionError => '오류';

  @override
  String get hubSessionInterrupted => '중단됨';

  @override
  String get hubSessionOutputLimit => '출력 한도 도달';

  @override
  String get hubSessionNoChanges => '아직 변경된 파일이 없어요';

  @override
  String get hubSessionShellChangesHint => 'shell 명령어로 변경된 파일은 여기에 표시되지 않아요';

  @override
  String get hubSessionChanges => '채팅 변경 사항';

  @override
  String get hubSessionChangesNote => '불러온 기록에서 쓰기 및 편집 도구로 수행한 변경만 집계해요';

  @override
  String get hubSessionNoGoal => '아직 목표나 할 일이 없어요';

  @override
  String get hubSessionGoalHint => '복잡한 작업에서는 AI가 할 일을 정리하며, 진행 상황을 여기서 볼 수 있어요';

  @override
  String get hubSessionGoal => '목표';

  @override
  String get hubSessionPlanMode => '계획 모드';

  @override
  String get hubSessionPlanSwitching => '계획 모드 전환 중';

  @override
  String get hubSessionPlanHint => 'AI가 파일을 수정하지 않고 먼저 계획을 세워요';

  @override
  String get hubSessionTodos => '할 일';

  @override
  String get hubSessionNotStarted => '시작 전';

  @override
  String get hubSessionTokenSpeed => '토큰/초';

  @override
  String get hubSessionTurnUsage => '턴별 사용량';

  @override
  String get hubSessionNoSubagents => '호출된 서브 에이전트가 없어요';

  @override
  String get hubSessionDelegations => '위임 기록';

  @override
  String get hubTabTrajectory => '경로';

  @override
  String get hubTabChanges => '변경';

  @override
  String get hubTabFiles => '파일';

  @override
  String get hubTabProgress => '진행';

  @override
  String get hubTabContext => '컨텍스트';

  @override
  String get hubTabSubagents => '서브 에이전트';

  @override
  String get hubTabJobs => '백그라운드';

  @override
  String get hubSessionJobs => '백그라운드 작업';

  @override
  String get hubPlugins => '플러그인';

  @override
  String get hubSettingsFullAccessTitle => '전체 권한을 켤까요?';

  @override
  String get hubSettingsFullAccessBody => 'AI가 명령어를 실행하거나 파일을 수정하기 전에 더 이상 확인을 묻지 않아요.';

  @override
  String get hubSettingsStorageTitle => 'AI가 휴대폰 파일에 접근하도록 허용할까요?';

  @override
  String get hubSettingsStorageAllow => '접근 허용';

  @override
  String get hubSettingsStorageDenied => '저장공간 권한을 받지 못했어요. 시스템 설정에서 DSH Go에 \'모든 파일 접근 권한\'을 허용한 뒤 다시 시도해 주세요';

  @override
  String get hubSettingsRestartRequired => '엔진을 재시작하면 적용돼요';

  @override
  String get hubSettingsRestartNow => '지금 재시작';

  @override
  String get hubSettingsInterface => '인터페이스';

  @override
  String get hubSettingsChat => '채팅';

  @override
  String get hubSettingsAutoCommands => '명령어 자동 실행';

  @override
  String get hubSettingsPhoneFiles => '휴대폰 파일 접근';

  @override
  String get hubSettingsPhoneFilesHint => 'AI가 휴대폰 저장공간을 읽고 쓸 수 있어요';

  @override
  String get hubSettingsVisualReplies => '시각화 답변';

  @override
  String get hubSettingsVisualRepliesHint => '차트, 비교 카드, 탭 가능한 옵션';

  @override
  String get hubSettingsPhoneControl => '휴대폰 제어';

  @override
  String get hubSettingsPhoneControlHint => '화면을 보고 대신 탭해 드려요';

  @override
  String get hubSettingsPreferences => '개인 설정';

  @override
  String get hubSettingsAppearance => '외관';

  @override
  String get hubSettingsChatTextSize => '채팅 글자 크기';

  @override
  String get hubSettingsCollapseSteps => '완료 후 과정 접기';

  @override
  String get hubSettingsCollapseStepsHint => '사고 과정과 도구 호출을 한 줄로 접어요';

  @override
  String get hubSettingsWebPhoneLayout => '웹 모바일 레이아웃';

  @override
  String get hubSettingsWebPhoneLayoutHint => 'DSH Web을 휴대폰 화면에 맞게 재배치해요';

  @override
  String get hubSettingsEngineExtensions => '엔진 및 확장';

  @override
  String get hubSettingsEngine => '로컬 엔진';

  @override
  String get hubSettingsProviders => '모델';

  @override
  String get hubSettingsEngineSettings => '엔진 매개변수';

  @override
  String get hubSettingsShareConfig => '설정 공유';

  @override
  String get hubSettingsAllFeatures => '전체 기능';

  @override
  String get hubSettingsAbout => '정보';

  @override
  String get hubSettingsCommunity => '커뮤니티';

  @override
  String get hubSettingsLicenses => '오픈소스 라이선스';

  @override
  String get hubSettingsAccount => 'DeepSeek 계정';

  @override
  String get hubSettingsSigningIn => '로그인 중…';

  @override
  String get hubSettingsInvalidKey => 'API 키가 유효하지 않아 잔액을 조회할 수 없어요';

  @override
  String get hubSettingsNoApiKey => 'API 키가 설정되지 않았어요';

  @override
  String get hubSettingsApiKeyHint => 'API 키를 입력하면 바로 채팅할 수 있어요';

  @override
  String get hubSettingsSignInAccount => 'DeepSeek 계정 로그인';

  @override
  String get hubSettingsOrApiKey => '또는 API 키 입력';

  @override
  String get hubPluginShare => '플러그인 공유';

  @override
  String get hubPluginDetails => '플러그인 상세';

  @override
  String get hubPluginFeatured => '에디터 추천';

  @override
  String get hubPluginWebOnly => '웹 전용';

  @override
  String get hubPluginStars => '스타';

  @override
  String get hubPluginSource => '출처';

  @override
  String get hubPluginInstalledVersion => '설치된 버전';

  @override
  String get hubPluginRequiresDsh => '필요한 DSH 버전';

  @override
  String get hubPluginPackageName => '패키지 이름';

  @override
  String get hubPluginHomepage => '홈페이지';

  @override
  String get hubPluginRepository => '코드 저장소';

  @override
  String get hubPluginManageTitle => '플러그인 관리';

  @override
  String get hubPluginManage => '관리';

  @override
  String get hubPluginSafeModeInstall => '안전 모드에서는 설치할 수 없어요';

  @override
  String get hubPluginInstallCommand => '설치 명령어 보기';

  @override
  String get hubPluginInstallComputer => '컴퓨터에서 설치';

  @override
  String get hubPluginInstalling => '설치 중…';

  @override
  String get hubPluginAllowBuilds => '빌드 스크립트 허용 후 재시도';

  @override
  String get hubPluginRetryInstall => '설치 다시 시도';

  @override
  String get hubPluginOfficial => 'DSH 공식';

  @override
  String get hubPluginNotLoaded => '정상적으로 불러오지 못했어요';

  @override
  String get hubPluginComponents => '구성 요소';

  @override
  String get hubPluginSafeModeRemove => '안전 모드에서는 제거할 수 없어요';

  @override
  String get hubPluginRemoveCommand => '제거 명령어 보기';

  @override
  String get hubPluginRemoveComputer => '컴퓨터에서 제거';

  @override
  String get hubPluginUninstall => '제거';

  @override
  String hubSessionTurns(int count) {
    return '총 $count턴';
  }

  @override
  String hubSessionTurnsRunning(int count) {
    return '총 $count턴 · 진행 중';
  }

  @override
  String hubSessionStepCount(int count) {
    return '$count단계';
  }

  @override
  String hubSessionWaitTime(String duration) {
    return '$duration 동안 대기했어요';
  }

  @override
  String hubSessionTurn(int turn) {
    return '$turn번째 턴';
  }

  @override
  String hubSessionFileCount(int count) {
    return '파일 $count개 변경';
  }

  @override
  String hubSessionEditCount(int count) {
    return '$count회 편집';
  }

  @override
  String hubSessionTurnOf(int turn, int total) {
    return '$turn / $total턴';
  }

  @override
  String hubSessionCacheHit(String percent) {
    return '캐시 $percent 적중';
  }

  @override
  String get hubSessionBlocked => '차단됨';

  @override
  String hubSessionBlockedReason(String reason) {
    return '차단됨: $reason';
  }

  @override
  String hubSessionTodoSemantics(String content, String status) {
    return '$content, $status';
  }

  @override
  String get hubSettingsStorageBody => 'AI가 사진, 다운로드, 문서 등 휴대폰 파일을 읽고 수정할 수 있으며, 엔진이 한 번 재시작돼요.';

  @override
  String hubSettingsBalance(String amount) {
    return '잔액 $amount';
  }

  @override
  String hubSettingsBalanceLow(String amount) {
    return '잔액 $amount · 잔액 부족';
  }

  @override
  String hubSettingsAccountSemantics(String title, String subtitle) {
    return '계정: $title, $subtitle';
  }

  @override
  String hubSettingsHostSemantics(String name, String status) {
    return '원격 호스트: $name, $status';
  }

  @override
  String get hubSettingsApiKey => 'DeepSeek API 키';

  @override
  String hubPluginBrowserFailed(String address) {
    return '브라우저를 열지 못했어요. $address에 직접 접속해 주세요';
  }

  @override
  String hubPluginYearMonth(int year, String month) {
    return '$year년 $month월';
  }

  @override
  String hubPluginUpdateTo(String version) {
    return '$version 버전으로 업데이트';
  }

  @override
  String hubPluginInstallOn(String host) {
    return '$host에 설치';
  }

  @override
  String hubPluginComponentCount(int count) {
    return '$count개';
  }

  @override
  String get hubPluginComponentSeparator => ', ';

  @override
  String get hubGroupAi => 'AI';

  @override
  String get hubGroupCapabilities => '기능';

  @override
  String get hubGroupGeneral => '일반';

  @override
  String get hubGroupHosts => '호스트';

  @override
  String get hubGroupHelp => '도움말 및 정보';

  @override
  String get hubPersonalization => '개인화';

  @override
  String get hubPersonalizationAboutYou => '나에 대해';

  @override
  String get hubPersonalizationReplies => '답변';

  @override
  String get hubPersonalizationWorkStyle => '작업 방식';

  @override
  String get hubPrivacy => '개인정보 및 공유';

  @override
  String get hubPrivacySharing => '공유';

  @override
  String get hubInterfaceHome => '홈';

  @override
  String get hubInterfaceWebHint => 'DSH 공식 웹 버전';

  @override
  String get hubInterfaceOpenWeb => '웹 버전 열기';

  @override
  String get hubInterfacePhoneLayout => '모바일 레이아웃';

  @override
  String get hubTableTint => '표 배경색';

  @override
  String get hubTableTintFollow => '테마 따라가기';

  @override
  String get hubTableTintFill => '전체 연하게';

  @override
  String get hubTableTintNone => '배경 없음';

  @override
  String get hubTableTintFillHint => '행마다 연하게 구분되어 긴 표를 읽기 편해요';

  @override
  String get hubTableTintFollowHint => '머리글만 연하게 채우고 본문은 답변 배경을 따라가요';

  @override
  String get hubTableTintNoneHint => '격자선만 남겨 가장 가볍게 표시해요';

  @override
  String get hubAbout => 'DSH Go 정보';

  @override
  String get hubAboutAuthor => 'DSH Go 원작자';

  @override
  String get hubAboutWebsite => '개인 웹사이트';

  @override
  String get hubAboutBilibili => 'Bilibili 프로필';

  @override
  String get hubAboutX => 'X 프로필';

  @override
  String get hubAboutGithub => 'GitHub 프로필';

  @override
  String get hubAboutNewVersion => '새 버전 있음';

  @override
  String get hubValueSet => '설정됨';

  @override
  String get hubValueOff => '꺼짐';

  @override
  String get hubValueOneStep => '한 단계 남음';

  @override
  String get hubValueAllowed => '허용됨';

  @override
  String get hubValueNeedsSetup => '설정 필요';

  @override
  String hubValueHosts(int count) {
    return '$count대';
  }

  @override
  String get hubValueNoHosts => '추가 안 됨';

  @override
  String hubValuePlugins(int count) {
    return '$count개';
  }

  @override
  String get hubEngineStartup => '시작';

  @override
  String get hubThemeLightDark => '라이트/다크';

  @override
  String get hubPermissionPhone => '휴대폰';

  @override
  String get hubPermissionPhoneConfirm => '휴대폰 제어 확인';

  @override
  String get hubHardwareEnterSends => '외부 키보드 Enter로 전송';

  @override
  String get hubHardwareEnterSendsHint => '켜면 Shift+Enter로 줄바꿈해요. 화면 키보드는 계속 줄바꿈되며, Ctrl/⌘+Enter는 언제나 전송해요.';

  @override
  String get hubQuickPanel => '왼쪽 스와이프 빠른 메뉴';

  @override
  String get hubQuickPanelSwipe => '왼쪽으로 스와이프해 열기';

  @override
  String get hubQuickPanelSwipeHint => '채팅 화면에서 오른쪽에서 왼쪽으로 스와이프하세요. 코드 블록이나 표처럼 가로로 스크롤되는 영역에는 영향을 주지 않아요.';

  @override
  String get hubQuickPanelItems => '표시할 항목';

  @override
  String get hubQuickPanelItemsNone => '선택된 항목이 없어 왼쪽 스와이프로 열리지 않아요';

  @override
  String easterEggKnockHint(int remaining) {
    return '$remaining번 더 두드려 보세요';
  }

  @override
  String easterEggKeepsakePill(int unlocked, int total) {
    return '소장품 $unlocked/$total';
  }

  @override
  String get easterEggTicketEyebrow => 'DEEP-SEA SONAR · 비밀 채널';

  @override
  String get easterEggTicketTitle => '굴뚝 아래 숨겨진 문을 두드렸어요';

  @override
  String get easterEggTicketBody =>
      '여기까지 찾아와 주셔서 고마워요. DSH Go는 휴대폰 안에서 스스로 헤엄치는 작은 날치예요. 여러분의 기발한 상상들이 현실이 되는 길에 늘 함께할게요.';

  @override
  String get easterEggTicketFirstEcho => '처음 만난 날';

  @override
  String get easterEggTicketHull => '항해 버전';

  @override
  String get easterEggTicketBadges => '획득한 소장품';

  @override
  String get easterEggOpenCabinet => '심해 소장품함 열기';

  @override
  String get easterEggKeepTicket => '승선권 간직하기';

  @override
  String get easterEggCabinetTitle => '심해 소장품함';

  @override
  String get easterEggCabinetSubtitle => '항해 길 곳곳에 숨겨진 비밀 표식이에요. 앞으로 날치 명함에도 걸 수 있어요';

  @override
  String get easterEggViewTicket => '기념 승선권 다시 보기';

  @override
  String get easterEggBadgeUnlit => '미획득';

  @override
  String get easterEggBadgeKnockerTitle => '굴뚝을 두드린 이';

  @override
  String get easterEggBadgeKnockerDesc => '제작자 이름을 열 번 두드려 굴뚝 깊은 곳의 메아리를 들었어요';

  @override
  String get easterEggBadgeNightTitle => '심야 항해자';

  @override
  String get easterEggBadgeNightDesc => '모두가 잠든 고요한 새벽에도 심해와 주파수를 맞췄어요';

  @override
  String get easterEggBadgeNightHint => '힌트: 새벽 0:00–5:00 사이에 이곳을 찾아와 보세요';

  @override
  String get easterEggBadgeCabinTitle => '하우스의 단짝';

  @override
  String get easterEggBadgeCabinDesc => '컴패니언 하우스에 새 식구가 생겨 비밀을 나눌 이가 하나 늘었어요';

  @override
  String get easterEggBadgeCabinHint => '힌트: \'컴패니언 하우스\'에 컴패니언을 초대해 이야기를 들어 보세요';

  @override
  String get easterEggBadgeVoyagerTitle => '원양 탐험가';

  @override
  String get easterEggBadgeVoyagerDesc => 'chimneys.ai 해안을 다녀왔거나 먼 곳의 호스트를 연결했어요';

  @override
  String get easterEggBadgeVoyagerHint => '힌트: 위의 chimneys.ai를 둘러보거나 원격 호스트를 연결해 보세요';

  @override
  String get easterEggBadgeWorkshopTitle => '워크숍 크리에이터';

  @override
  String get easterEggBadgeWorkshopDesc => '워크숍에 작품이 등록되어 더 많은 선장님들과 나누게 됐어요';

  @override
  String get easterEggBadgeWorkshopHint => '힌트: \'워크숍\'에 작품을 등록하고 심사를 통과해 크리에이터 인장을 밝혀 보세요';

  @override
  String get stargazerBadgeTitle => '별바다 동행자';

  @override
  String stargazerBadgeDesc(String login) {
    return 'GitHub에서 DSH Go에 별을 밝혔어요 · @$login 각인 완료';
  }

  @override
  String get stargazerBadgeHint => '힌트: 정보 페이지에서 GitHub Star를 인증해 나만의 금빛 명판을 주조해 보세요';

  @override
  String get stargazerInviteEyebrow => 'STARGAZER · 기념 별 배지';

  @override
  String get stargazerInviteTitle => '별바다 동행자 · 픽셀 명판';

  @override
  String get stargazerInviteBody => 'GitHub Star를 남기면 금별을 박고 뒷면에 각인을 새겨 드려요';

  @override
  String get stargazerInviteAction => '살펴보기 / 인증';

  @override
  String get stargazerPlaqueEyebrow => 'STARGAZER TAG';

  @override
  String get stargazerPlaqueTitle => '탭하여 3D로 자세히 보기';

  @override
  String get stargazerTiltHint => '드래그해 360° 회전 감상 · 버튼으로 앞뒷면 뒤집기';

  @override
  String get stargazerSheetTitle => '명판 자세히 보기';

  @override
  String get stargazerInspectFront => '앞면 양각';

  @override
  String get stargazerInspectBack => '뒷면 각인';

  @override
  String get stargazerInspectZoom => '확대 보기';

  @override
  String get stargazerSheetLead =>
      '모든 Star 하나하나가 이 작은 날치가 더 먼 바다로 나아가는 등대가 돼요. 쓰기 권한 없는 GitHub 읽기 전용 인증을 마치면 이 에나멜 금빛 배지에 당신의 이름이 영구 각인돼요.';

  @override
  String get stargazerSignInTitle => 'GitHub 연결 후 Star 인증';

  @override
  String get stargazerSignInLead => '공개 프로필과 공개 Star 여부만 확인해요 (저장소 접근·쓰기 권한 없음).';

  @override
  String stargazerVerifySignedIn(String login) {
    return '@$login 인증하고 배지 주조하기';
  }

  @override
  String get stargazerConnectAndVerify => 'GitHub 연결하고 인증하기';

  @override
  String get stargazerOpenRepo => 'GitHub 저장소에서 Star 남기기';

  @override
  String stargazerChecking(String login) {
    return '@$login 계정의 Star 기록을 확인하고 있어요…';
  }

  @override
  String stargazerNotYetStarred(String login) {
    return '@$login 계정은 연결됐지만 아직 저장소에서 Star를 찾지 못했어요. 아래에서 Star를 누른 뒤 돌아와 \'다시 확인하기\'를 누르면 바로 주조할 수 있어요!';
  }

  @override
  String get stargazerVerifyAgain => 'Star 눌렀어요, 다시 확인하기';

  @override
  String get stargazerNetworkError => '지금은 GitHub에 연결할 수 없어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get stargazerUnconfigured => '이 빌드에는 GitHub 로그인 설정이 포함되어 있지 않아 정식 릴리스에서 인증할 수 있어요.';

  @override
  String get stargazerForgedTitle => '금빛 별 배지가 완성됐어요';

  @override
  String get stargazerForgedBody => '이 배지는 정보 페이지와 심해 소장품함에 영구 전시돼요. 다음에 컴패니언 하우스에 들르면 전해 줄 감사 인사도 기다리고 있어요.';

  @override
  String get stargazerEngravedAccount => '각인된 계정';

  @override
  String get stargazerEngravedDate => 'Star 인증일';

  @override
  String get stargazerSwitchAccount => 'GitHub 계정 전환';

  @override
  String get whaleIslandTitle => '고래섬 · 3D 디오라마';

  @override
  String whaleIslandNumberedTitle(int serialNo) {
    return '제$serialNo호 고래섬';
  }

  @override
  String get whaleIslandCardLitPendingSubtitle => '따뜻한 불이 켜졌어요 · 글로벌 고래섬 번호를 동기화해 보세요';

  @override
  String get whaleIslandOneTapStarCta => 'Star 남기고 나만의 고래섬 받기';

  @override
  String whaleIslandVerifyNowSignedIn(String login) {
    return '이미 Star를 눌렀나요? @$login 바로 인증';
  }

  @override
  String get whaleIslandVerifyNowConnect => '이미 Star를 눌렀나요? GitHub 연결하고 바로 받기';

  @override
  String get whaleIslandReturnGuideSignedIn => 'Star를 누르고 앱으로 돌아오면 자동으로 인증하고 고유 번호를 새겨 드려요';

  @override
  String get whaleIslandReturnGuideSignIn => 'Star를 누르고 돌아온 뒤 GitHub를 연결하면 전 세계 단 하나뿐인 번호를 받을 수 있어요';

  @override
  String whaleIslandDaysTogether(int days) {
    return '함께한 지 $days일';
  }

  @override
  String get whaleIslandMoodNight => '심야';

  @override
  String get whaleIslandMoodSunset => '노을';

  @override
  String get whaleIslandMoodMorning => '아침';

  @override
  String get whaleIslandCamOverview => '전체';

  @override
  String get whaleIslandCamWhale => '아기 고래';

  @override
  String get whaleIslandCamPlaque => '명판';

  @override
  String get whaleIslandSyncNumber => '고래섬 번호 동기화';

  @override
  String get whaleIslandSyncingNumber => '글로벌 고래섬 번호를 발급받고 있어요…';

  @override
  String get whaleIslandClaimSyncError =>
      'Star 인증은 완료됐어요! 지금은 고래섬 번호 서버에 연결할 수 없으니 언제든 \'고래섬 번호 동기화\'를 눌러 고유 번호를 받아 주세요.';

  @override
  String get whaleIslandClaimUnauthorized => 'GitHub 로그인 상태가 만료됐어요. 다시 연결한 뒤 고래섬 번호를 동기화해 주세요.';

  @override
  String get whaleIslandStageLoading => '3D 고래섬의 따뜻한 불을 켜고 있어요…';

  @override
  String get whaleIslandStageUnavailable => '지금은 3D 고래섬 엔진을 불러올 수 없어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get whaleIslandZeroScopeNote => '저장소 쓰기 권한 없음 · 공개 Star 상태만 확인';

  @override
  String whaleIslandUnlockCelebration(int serialNo) {
    return '집에 오신 걸 환영해요, 제$serialNo호 고래섬의 주인님';
  }

  @override
  String whaleIslandStatsScarcity(int claimed, String nextSerial) {
    return '관측자 $claimed명 입주 완료 · 다음 순번 NO. $nextSerial';
  }

  @override
  String get whaleIslandSettingsEntryTitle => '고래섬 · 나만의 3D 하우스';

  @override
  String get whaleIslandSettingsEntryUnlit => 'Star 남기고 고유 번호 받기';

  @override
  String get whaleIslandEntryValueUnlit => 'Star로 받기';

  @override
  String whaleIslandSettingsEntryLit(int serial) {
    return '제$serial호 고래섬 · 360° 디오라마 입장';
  }

  @override
  String get whaleIslandStarPromptCardTitle => 'Star를 밝히고 전 세계 유일한 3D 하우스를 받아 가세요';

  @override
  String get whaleIslandStarPromptCardSub => '829,440가지 고유 조합 · 전용 메탈 양각 번호 명판';

  @override
  String get whaleIslandStarPromptPreviewBtn => '3D 미리 구경하기';

  @override
  String get whaleIslandPosterBtn => '카드';

  @override
  String get whaleIslandPosterTitle => '고래섬 카드';

  @override
  String get whaleIslandPosterSave => '사진에 저장';

  @override
  String get whaleIslandPosterShare => '카드 공유';

  @override
  String get whaleIslandPosterSaved => '사진에 저장했어요';

  @override
  String get whaleIslandPosterSaveFailed => '저장에 실패했어요. 시스템 공유를 이용해 보세요';

  @override
  String get whaleIslandPosterUnlitHint => 'Star를 밝히고 고유 번호를 받아 보세요';

  @override
  String get whaleIslandCardUnnumbered => '고래섬 · 번호 미지정';

  @override
  String get whaleIslandCardPalette => '카드 배색';

  @override
  String get whaleIslandCardVerseCreamStudio => '오후의 햇살이 캔버스에 내려앉아요.\n서두를 일은 아무것도 없어요.';

  @override
  String get whaleIslandCardVerseMidnightGalaxy => '밤이 아주 깊어져도\n별과 등불은 아직 깨어 있어요.';

  @override
  String get whaleIslandCardVerseForestLetter => '편지를 반쯤 쓰는 사이\n창밖 나무들이 조금 더 푸르러졌어요.';

  @override
  String get whaleIslandCardVerseSunsetAmber => '해가 천천히 저물어 갈 때\n작은 집의 불빛이 환하게 켜져요.';

  @override
  String get whaleIslandCardVerseDeepseaCabin => '창밖에는 아주 깊은 바다,\n선실 안에는 포근한 불빛.';

  @override
  String get whaleIslandCardVerseSakuraLoft => '차가 반쯤 식어 가는 동안에도\n꽃잎은 계속 흩날려요.';

  @override
  String get whaleIslandPosterSubtitle => '829,440가지 희귀 유전자 · 전 세계 유일한 번호 부여 컬렉션';

  @override
  String whaleIslandGithubIdTag(int id) {
    return 'ID #$id';
  }

  @override
  String get settingsEnhanceTitle => '프롬프트 강화';

  @override
  String get settingsEnhanceModel => '강화에 사용할 모델';

  @override
  String get settingsEnhanceTest => '연결 테스트';

  @override
  String get settingsEnhanceTestHint => '현재 키와 모델로 최소한의 요청을 한 번 보내 연결을 확인합니다';

  @override
  String get settingsEnhanceTesting => '테스트 중…';

  @override
  String get settingsEnhanceTestOk => '연결 정상';

  @override
  String settingsEnhanceTestOkReply(String reply) {
    return '연결되었습니다. 모델 응답: $reply';
  }

  @override
  String get settingsEnhanceNoKey => 'API 키가 아직 없습니다. \'모델\'에서 추가하세요';

  @override
  String get settingsEnhanceBadKey => 'API 키가 유효하지 않거나 만료되었습니다';

  @override
  String get settingsEnhanceBusy => '요청이 너무 많습니다. 잠시 후 다시 시도하세요';

  @override
  String get settingsEnhanceNetwork => '네트워크에 연결할 수 없거나 시간이 초과되었습니다';

  @override
  String get settingsEnhanceServer => '모델 서비스에서 오류가 발생했습니다';

  @override
  String get settingsEnhanceIncomplete => '모델 출력이 잘렸습니다';

  @override
  String get iosSaveToFiles => '\'파일\'에 저장';

  @override
  String get iosFilesFolderHint => '파일 앱의 DSH Go 폴더';

  @override
  String get iosSavingToFiles => '\'파일\'에 저장하는 중…';

  @override
  String get iosCommandExportDescription => '이 채팅의 전체 기록을 ZIP으로 묶어 공유하거나 \'파일\'에 저장해요';

  @override
  String get iosEnableBanners => '배너가 표시되지 않으면 시스템 설정에서 \'배너\'를 켜주세요';

  @override
  String get iosNotificationSettingsFailed => '시스템 설정을 열지 못했어요. \'설정 → DSH Go → 알림\'에서 켜주세요.';

  @override
  String get iosRemoteAlertsRequirement =>
      '원격 호스트 알림을 받으려면 앱이 포그라운드에 있어야 하며, 백그라운드로 전환되면 잠시 후 시스템이 연결을 일시 중지해요. 로컬 작업은 백그라운드 보호로 계속 실행할 수 있어요.';

  @override
  String get iosVoiceSystemHint => '시스템 음성 인식을 사용해요';

  @override
  String get iosVoiceAllowSystem => '시스템 설정에서 음성 인식을 허용해 주세요';

  @override
  String get iosPluginsPermissionLocalThirdParty =>
      '플러그인은 DSH와 동일한 권한을 가져요. 워크스페이스 샌드박스 제한 없이 파일 읽기/쓰기, 명령 실행, API 키 읽기가 가능해요.\n\n서드파티 제공 플러그인으로 DSH 공식 검토를 거치지 않았어요.';

  @override
  String get iosPluginsPermissionLocalTrusted =>
      '플러그인은 DSH와 동일한 권한을 가져요. 워크스페이스 샌드박스 제한 없이 파일 읽기/쓰기, 명령 실행, API 키 읽기가 가능해요.\n\n신뢰하는 플러그인만 설치하세요.';

  @override
  String get iosIconChanged => '앱 아이콘을 변경했어요';

  @override
  String get iosPhotosDenied => '사진 권한이 없어 저장하지 못했어요';

  @override
  String get iosRelocationOriginUnavailable => '이전 채팅을 발견했지만 원래 경로를 찾을 수 없어요. 데이터는 안전하지만 아직 이 채팅을 이어서 진행할 수 없어요.';

  @override
  String get iosRelocationSessionIsolated => '일부 채팅을 마이그레이션하지 못해 원본 파일과 로그를 별도로 보관했어요. \'진단\'에서 내보내 제보할 수 있어요.';

  @override
  String get iosAccessSubtitle => '각 기능에 필요한 iOS 시스템 권한';

  @override
  String get iosLinuxTitle => 'Linux 환경';

  @override
  String get iosLinuxIntro =>
      '설치 후 로컬 엔진을 재시작하면 일반 명령이 Linux에서 실행되며 Python 등은 apk로 별도 설치할 수 있어요.\n\n시스템 변경은 여전히 개별 승인이 필요하며 앱 접근은 워크스페이스와 임시 디렉터리로 제한돼요.';

  @override
  String get iosLinuxInstall => 'Linux 환경 설치';

  @override
  String get iosLinuxDownloadSize => '약 4 MB';

  @override
  String get iosLinuxDownloading => '다운로드 중';

  @override
  String get iosLinuxVerifying => '검증 중';

  @override
  String get iosLinuxExtracting => '압축 해제 중';

  @override
  String get iosLinuxFinishing => '마무리 중';

  @override
  String get iosLinuxSystem => '시스템';

  @override
  String get iosLinuxStorage => '사용 공간';

  @override
  String get iosLinuxUninstall => 'Linux 환경 제거';

  @override
  String get iosLinuxUninstallBody => 'Linux 환경과 내부에 설치된 모든 소프트웨어가 삭제돼요. 워크스페이스 파일은 안전하게 유지돼요.';

  @override
  String get iosLinuxUninstallConfirm => '제거';

  @override
  String get iosLinuxUninstalling => '제거하는 중…';

  @override
  String get iosLinuxRestartEngine => '설치가 완료되었어요. 명령에서 사용하려면 이 기기의 로컬 엔진을 재시작해 주세요.';

  @override
  String get iosLinuxErrorNetwork => '다운로드에 실패했어요. 네트워크를 확인한 뒤 다시 시도해 주세요.';

  @override
  String get iosLinuxErrorDamaged => '다운로드한 파일이 완전하지 않아 삭제했어요. 다시 시도해 주세요.';

  @override
  String get iosLinuxErrorNoSpace => '기기의 저장 공간이 부족해요.';

  @override
  String get iosLinuxErrorInUse => 'Linux 환경이 사용 중이에요. 제거하려면 앱을 다시 열어주세요.';

  @override
  String get iosLinuxErrorOther => '완료하지 못했어요. 다시 시도해 주세요.';

  @override
  String get iosLinuxState => '상태';

  @override
  String get iosLinuxStatePaused => '일시 중지됨';

  @override
  String get iosLinuxSuspendedBody =>
      '지난번 종료 시 실행 중인 Linux 명령이 남아 있어 앱이 비정상 종료되었을 수 있어요.\n\n반복 종료를 막기 위해 Linux를 일시 중지했어요(다른 기능에는 영향이 없어요). 필요할 때 다시 켤 수 있어요.';

  @override
  String get iosLinuxResume => 'Linux 환경 다시 켜기';

  @override
  String get iosLinuxResumed => '다시 켰어요. 명령에서 사용하려면 로컬 엔진을 재시작해 주세요.';

  @override
  String get iosLinuxErrorBusy => 'Linux 환경이 아직 사용 중이에요. 명령이 끝난 뒤 다시 시도하거나 앱을 다시 열어주세요.';

  @override
  String get iosPhoneLinkTitle => '온디바이스 연결';

  @override
  String get iosPhoneLinkIntro =>
      '컴퓨터에 계속 연결하지 않고도 이 iPhone의 개발자 서비스를 통해 화면 읽기, 탭, 입력을 수행해요. 먼저 개발자 모드를 켜고 LocalDevVPN에 연결해 주세요.\n\n작업당 처음 한 번만 승인하면 최대 30분 동안 사용할 수 있으며 언제든 일시 중지할 수 있어요.';

  @override
  String get iosPhoneLinkUnavailable => 'iOS 17 이상이 필요해요.';

  @override
  String get iosPhoneLinkStepPairing => '페어링 자격 증명 가져오기';

  @override
  String get iosPhoneLinkPairingHint => 'Mac 또는 Windows 컴퓨터에서 생성한 원격 페어링 파일(.plist)';

  @override
  String get iosPhoneLinkPairingDevice => '이 기기에 저장';

  @override
  String get iosPhoneLinkPairingSession => '이번 한 번만 사용(앱 종료 시 삭제)';

  @override
  String get iosPhoneLinkPairingLocked => '저장된 자격 증명은 기기 잠금을 해제해야 읽을 수 있어요';

  @override
  String get iosPhoneLinkPairingUnreadable => '저장된 자격 증명을 읽을 수 없어요. 다시 가져와 주세요.';

  @override
  String get iosPhoneLinkImport => '가져오기';

  @override
  String get iosPhoneLinkReplace => '교체';

  @override
  String get iosPhoneLinkLegacy => '이전 버전에서 남은 페어링 파일을 찾았어요';

  @override
  String get iosPhoneLinkLegacyHint => '마이그레이션하면 선택한 방식으로 저장한 뒤 기존 파일을 삭제해요. 그전에는 사용하지 않아요.';

  @override
  String get iosPhoneLinkMigrate => '마이그레이션';

  @override
  String get iosPhoneLinkStepEnable => '개발자 연결 켜기';

  @override
  String get iosPhoneLinkEnableHint => '기본적으로 꺼져 있어요. 끄면 진행 중인 휴대폰 작업이 즉시 중지돼요.';

  @override
  String get iosPhoneLinkStepCheck => '연결 확인';

  @override
  String get iosPhoneLinkCheckHint => 'VPN, 페어링, 개발자 서비스가 모두 정상인지 확인해요';

  @override
  String get iosPhoneLinkCheck => '확인';

  @override
  String get iosPhoneLinkChecked => '연결 정상';

  @override
  String get iosPhoneLinkReadOnly => '연결은 정상이며 화면 읽기와 앱 열기가 가능해요. 탭, 스크롤, 입력에는 XCTest 확장이 필요해요.';

  @override
  String get iosPhoneLinkErrorServices =>
      '현재 개발자 서비스가 이 CoreDevice 연결을 지원하지 않아요(이미지가 이미 마운트된 경우 다시 다운로드해도 해결되지 않을 수 있어요).\n\nXCTest 확장을 사용하거나 직접 조작해 주세요.';

  @override
  String get iosPhoneLinkDdi => '개발자 디스크 이미지';

  @override
  String get iosPhoneLinkDdiHint =>
      '일부 기능에 필요해요(약 17 MB). Apple 공식 사이트가 아닌 서드파티 DeveloperDiskImage 미러에서 다운로드하며, 고정 해시 검증 후 Apple이 이 기기에 맞게 개인화해요.';

  @override
  String get iosPhoneLinkDdiPrepare => '준비';

  @override
  String get iosPhoneLinkDdiMount => '마운트';

  @override
  String get iosPhoneLinkDdiMounted => '마운트됨';

  @override
  String get iosPhoneLinkDdiMountedHint => '이 기기에서 개발자 디스크 이미지가 감지되었어요. 다시 다운로드할 필요가 없어요.';

  @override
  String get iosPhoneLinkDdiCachedHint => '이미지가 기기에 캐시되었어요. LocalDevVPN에 연결한 뒤 \'마운트\'를 누르면 Apple이 개인화하고 마운트해요.';

  @override
  String get iosPhoneLinkDdiDownloadOnly => '이미지 캐시 먼저 다운로드';

  @override
  String get iosPhoneLinkDdiDownloadOnlyHint =>
      'LocalDevVPN 없이도 GitHub에 접속 가능한 네트워크에서 먼저 다운로드한 뒤 LocalDevVPN으로 전환해 마운트할 수 있어요';

  @override
  String get iosPhoneLinkDdiDownload => '다운로드';

  @override
  String get iosPhoneLinkWorking => '처리 중…';

  @override
  String iosPhoneLinkDownloading(String done, String total) {
    return '다운로드 중 $done / $total';
  }

  @override
  String get iosPhoneLinkClear => '페어링 자격 증명 지우기';

  @override
  String get iosPhoneLinkClearHint => '개발자 연결도 함께 꺼져요. 컴퓨터나 \'파일\'에 있는 원본 파일은 직접 삭제해 주세요.';

  @override
  String get iosPhoneLinkClearConfirm => '페어링 자격 증명을 지울까요?';

  @override
  String get iosPhoneLinkEnhanceTitle => '선택 확장';

  @override
  String get iosPhoneLinkXctest => 'XCTest 확장';

  @override
  String get iosPhoneLinkXctestHint =>
      'UI 요소를 읽으려면 PhoneRunner를 별도로 설치하고 서명해야 해요. 끄면 온디바이스 연결을 사용해요.\n\n일부 앱은 재로그인을 요구하거나 실행을 거부할 수 있어요.';

  @override
  String get iosPhoneLinkClipboardTitle => '앱으로 돌아와 기존 클립보드 복원';

  @override
  String get iosPhoneLinkClipboardHint => '입력 시 클립보드를 임시로 사용했어요. 대상 앱에서 붙여넣기가 끝났거나 취소되었는지 확인한 뒤 복원해 주세요.';

  @override
  String get iosPhoneLinkClipboardRestore => '복원';

  @override
  String get iosPhoneLinkClipboardOverwrite => '현재 클립보드를 덮어쓰고 복원';

  @override
  String get iosPhoneLinkClipboardDiscard => '저장된 이전 클립보드 버리기';

  @override
  String get iosPhoneLinkErrorBusy =>
      '다른 연결 준비 작업이 아직 진행 중이에요. \'온디바이스 연결\'로 돌아가 취소를 누르고 LocalDevVPN 연결을 확인한 뒤 다시 점검하세요.';

  @override
  String get iosPhoneLinkErrorForeground => '앱이 열려 있고 기기 잠금이 해제된 상태에서 진행해 주세요.';

  @override
  String get iosPhoneLinkErrorPairingInvalid => '사용할 수 있는 원격 페어링 자격 증명 파일이 아니에요.';

  @override
  String get iosPhoneLinkErrorStorage => '저장 실패: \'이 기기에 저장\'을 사용하려면 기기 암호를 설정해야 해요.';

  @override
  String get iosPhoneLinkErrorPairingRequired => '먼저 페어링 자격 증명을 가져와 주세요.';

  @override
  String get iosPhoneLinkErrorTunnel => '온디바이스 서비스에 연결할 수 없어요. LocalDevVPN이 연결되어 있고 개발자 모드가 켜져 있는지 확인한 뒤 다시 확인해 주세요.';

  @override
  String get iosSpeechCallEndNoRecognizer =>
      '사용 가능한 음성 인식 방식이 없어요. DeepSeek 계정에 로그인하거나 API 키를 입력하거나 다른 클라우드 음성 인식을 설정해 주세요.\n\niOS에서는 아직 로컬 음성 모델 다운로드를 지원하지 않아요.';

  @override
  String get iosSpeechCallEndNoRecognizerSignedIn =>
      '현재 연결에서는 로그인한 계정으로 통화 녹음을 인식할 수 없어요(예: DSH Remote 중계 사용 시).\n\nDeepSeek API 키를 입력하거나 다른 클라우드 음성 인식을 설정해 주세요(iOS에서는 로컬 음성 모델을 지원하지 않아요).';

  @override
  String get iosPhoneLinkErrorPairingRejected => '기기에서 이 페어링 자격 증명을 수락하지 않았어요. 새로 생성해 다시 가져와 주세요.';

  @override
  String get iosPhoneLinkErrorDdiNeeded => '먼저 개발자 디스크 이미지를 준비해야 해요.';

  @override
  String get iosPhoneLinkErrorDdiDownload => '이미지 다운로드에 실패했어요. 네트워크를 확인한 뒤 다시 시도해 주세요.';

  @override
  String get iosPhoneLinkErrorDdiIntegrity => '다운로드한 이미지가 무결성 검증을 통과하지 못해 삭제했어요.';

  @override
  String get iosPhoneLinkErrorDdiUnsupported => '이 기기 모델이나 iOS 버전에 맞는 이미지가 없어요.';

  @override
  String get iosPhoneLinkErrorDdiMount => '마운트에 실패했어요. 이미 사용 중인 다른 이미지는 덮어쓰지 않아요.';

  @override
  String get iosPhoneLinkErrorClipboardChanged => '이후 다른 내용이 복사되어 복원하지 않았어요.';

  @override
  String get iosPhoneLinkFaulted => '이전 연결이 정상 종료되었는지 확인하지 못했어요';

  @override
  String get iosPhoneLinkFaultedHint =>
      '두 연결이 동시에 기기를 제어하지 않도록 새 연결을 일시 중지했어요.\n\n이전 연결 종료가 확인되면 자동으로 복구되며, 계속 복구되지 않으면 백그라운드에서 앱을 강제 종료한 뒤 다시 열어주세요.';

  @override
  String iosPhoneLinkErrorOther(String code) {
    return '완료하지 못했어요($code).';
  }

  @override
  String get iosPetPipTitle => '펫 화면 속 화면(PiP)';

  @override
  String get iosPetPipHint => '백그라운드 유지를 도울 수 있는 선택형 펫 미니 창이에요. 휴대폰 제어는 시스템 연속 작업을 사용하므로 미리 PiP를 켜거나 펫을 고를 필요는 없어요.';

  @override
  String get iosPetPipRequired => '선택 사항, 기본 꺼짐';

  @override
  String get iosPetPipReady => '준비 완료, 휴대폰 작업이 시작될 때 나타나요';

  @override
  String get iosPetPipKeepingAlive => '앱이 백그라운드에서 계속 실행되도록 유지 중이에요';

  @override
  String get iosPetPipAlways => '작업이 끝난 뒤에도 유지';

  @override
  String get iosPetPipStart => '화면 속 화면 시작';

  @override
  String get iosPetPipStartHint => '화면 속 화면이 자동으로 나타나지 않으면 여기를 눌러 열어주세요';

  @override
  String get iosPetPipPaused => '화면 속 화면에서 휴대폰 작업이 일시 중지되었어요';

  @override
  String get iosPetPipReview => '계속 또는 중지';

  @override
  String get iosPetPipResume => '재개';

  @override
  String get iosPetPipChoosePet => '펫 선택';

  @override
  String get iosPetPipErrorNoPet => '먼저 펫을 선택해 주세요';

  @override
  String get iosPetPipErrorUnsupported => '이 기기는 화면 속 화면을 지원하지 않아요';

  @override
  String get iosPetPipErrorLocked => '화면이 잠겨 화면 속 화면이 중지되었어요';

  @override
  String get iosPetPipErrorAudio => '녹음, 통화 또는 다른 오디오가 재생되어 화면 속 화면이 중지되었어요';

  @override
  String get iosPetPipErrorPack => '이 펫의 리소스에 문제가 있어요. 다른 펫을 선택해 보세요.';

  @override
  String get iosPetPipErrorStart => '화면 속 화면을 열지 못했어요';

  @override
  String get iosPetPipErrorClosed => '화면 속 화면이 닫혔어요';

  @override
  String iosPetPipErrorOther(String code) {
    return '화면 속 화면이 중지되었어요($code)';
  }

  @override
  String get iosPetPipChoosePetHint => '펫 설정에서 선택해 주세요';

  @override
  String get iosPetPipReopen => '화면 속 화면 다시 준비';

  @override
  String get launchScreenTitle => '시작 화면';

  @override
  String get launchDefault => '기본값';

  @override
  String get launchCustom => '사용자 지정';

  @override
  String get launchFit => '맞춤 방식';

  @override
  String get launchFitFill => '채우기';

  @override
  String get launchFitCenter => '가운데';

  @override
  String get launchFrame => '위치 조정';

  @override
  String get launchBackground => '배경색';

  @override
  String get launchBackdropAuto => '자동';

  @override
  String get launchBackdropEdge => '이미지에서 추출';

  @override
  String get launchBackdropWhite => '흰색';

  @override
  String get launchBackdropBlack => '검은색';

  @override
  String get launchSound => '소리 재생';

  @override
  String get launchSoundHint => '동영상 자체 소리를 재생하며 무음/진동 모드에서는 울리지 않아요';

  @override
  String get launchReplace => '이미지 또는 동영상 변경';

  @override
  String get launchPreview => '미리보기';

  @override
  String get launchFooter => '이미지/움직이는 이미지는 8 MB 이하, 동영상은 30 MB 이하. 콜드 스타트 시 끝까지 한 번 재생되며 탭하면 건너뛸 수 있어요';

  @override
  String get launchChanged => '시작 화면을 변경했어요';

  @override
  String launchChangedSize(String size) {
    return '시작 화면을 변경했어요 · $size';
  }

  @override
  String get launchTooLarge => '이미지가 8 MB를 초과해요';

  @override
  String get launchOverLimit => '파일이 30 MB를 초과해요';

  @override
  String get launchUnsupported => 'PNG, JPEG, WebP, GIF, MP4 형식만 지원해요';

  @override
  String get launchUnreadable => '이 파일을 읽을 수 없어요';

  @override
  String get launchUnavailable => '앨범을 열 수 없어요';

  @override
  String get launchBroken => '읽을 수 없음';

  @override
  String get iconShortcutRow => '이미지 바로가기';

  @override
  String get iconShortcutRowSubtitle => '내가 고른 이미지로 홈 화면에 바로가기를 만들어요';

  @override
  String get iconShortcutPick => '이미지 선택';

  @override
  String get iconShortcutChange => '다른 이미지';

  @override
  String get iconShortcutHint => '드래그하거나 두 손가락으로 크기 조절';

  @override
  String get iconShortcutName => '이름';

  @override
  String get iconShortcutAdd => '홈 화면에 추가';

  @override
  String get iconShortcutNote =>
      'Android 정책상 앱 아이콘 자체를 임의 이미지로 바꿀 수 없어 DSH Go를 여는 별도 바로가기를 추가해요. 일부 런처에서는 모서리에 작은 배지가 붙을 수 있어요';

  @override
  String get iconShortcutAdded => '홈 화면에 추가했어요';

  @override
  String get iconShortcutConfirm => '표시되는 팝업 창에서 확인해 주세요';

  @override
  String get iconShortcutNoDialog => '팝업이 안 뜨나요? 시스템 설정에서 DSH Go의 홈 화면 바로가기 생성 권한을 허용해 주세요';

  @override
  String get iconShortcutSettings => '설정 열기';

  @override
  String get iconShortcutUnsupported => '이 홈 화면은 바로가기 추가를 지원하지 않아요';

  @override
  String get iconShortcutFailed => '추가하지 못했어요. 잠시 후 다시 시도해 주세요';

  @override
  String get searchKwLaunchScreen => '시작 화면,스플래시,실행 화면,시작 애니메이션,환영 화면,시작 소리,시작 동영상,launch screen';

  @override
  String get searchKwIconShortcut => '바로가기,사용자 지정 아이콘,홈 화면 이미지,아이콘 변경,shortcut';

  @override
  String get linuxTitle => 'Linux 환경';

  @override
  String get linuxSubtitle => '휴대폰에서 gh, Python, git 등의 CLI 도구를 실행해요';

  @override
  String get linuxSwitch => 'Linux 켜기';

  @override
  String get linuxStatus => '상태';

  @override
  String get linuxFirstHint => '처음 켤 때 약 3.5 MB의 기본 시스템을 다운로드하며 1–2분 걸려요. 이후에는 몇 초 만에 시작돼요.';

  @override
  String get linuxMemoryNote => '켜두면 메모리를 약 100 MB 이상 추가로 사용해요. 끄면 메모리가 해제되지만 다시 켜려면 앱을 재시작해야 해요.';

  @override
  String get linuxStateOn => '켜짐';

  @override
  String get linuxStateOff => '꺼짐';

  @override
  String get linuxStateInstalling => '준비 중';

  @override
  String get linuxStateStopping => '끄는 중';

  @override
  String get linuxStateFailed => '오류 발생';

  @override
  String get linuxStateUnavailable => '사용 불가';

  @override
  String get linuxStageDownload => '기본 시스템 다운로드';

  @override
  String get linuxStageDisk => '디스크 준비';

  @override
  String get linuxStageBoot => '시작 중';

  @override
  String get linuxStageTools => '도구 설치';

  @override
  String get linuxEngineOffline => '로컬 엔진이 실행 중이지 않아요. 엔진을 시작한 뒤 Linux를 켜주세요.';

  @override
  String get linuxRequestFailed => '엔진과 통신하지 못했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get linuxRestartRequired => 'Linux가 중지되었어요. 다시 켜려면 앱을 다시 열어주세요.';

  @override
  String get linuxReopenApp => '앱 다시 열기';

  @override
  String get linuxReopenFailed => '앱을 자동으로 다시 열지 못했어요. 직접 종료한 뒤 다시 열어주세요.';

  @override
  String linuxErrorWithCode(String code) {
    return '켜지 못했어요: $code';
  }

  @override
  String get linuxReinstall => 'Linux 재설치';

  @override
  String get linuxReinstallHint => 'Linux 내부의 모든 내용을 삭제하고 다음에 켤 때 새로 설치해요';

  @override
  String get linuxReinstallAfterRestart => '이번 실행에서 이미 Linux를 사용했어요. 재설치하려면 앱을 완전히 종료한 뒤 다시 열어주세요';

  @override
  String get linuxReinstallTitle => 'Linux를 재설치할까요?';

  @override
  String get linuxReinstallBody =>
      '설치된 소프트웨어와 Python 패키지, Linux 내부 전용 파일, 로그인 상태(예: gh) 등 Linux 내 모든 데이터가 삭제돼요. 채팅 워크스페이스 파일은 영향을 받지 않아요.\n\n재설치 후 스위치는 꺼진 상태로 유지되며, 다음에 켤 때 새로 다운로드해 설치해요.';

  @override
  String linuxRetainedRefused(String code) {
    return '이전 Linux 데이터가 더 이상 호환되지 않아요(앱 업데이트 후 흔히 발생해요). 실수로 삭제되지 않도록 자동으로 덮어쓰지 않아요. \'Linux 재설치\'를 눌러 비운 뒤 다시 켜주세요. ($code)';
  }

  @override
  String get linuxReinstallRestart => '이번 실행에서 이미 Linux를 사용해 파일이 점유 중일 수 있어요. 앱을 완전히 종료하고 다시 연 뒤 \'Linux 재설치\'를 눌러주세요.';

  @override
  String linuxReinstallFailed(String code) {
    return '재설치하지 못했어요: $code';
  }

  @override
  String get linuxProxyTitle => '네트워크 프록시';

  @override
  String get linuxProxyFooter => 'Linux 내부 명령에만 적용돼요. Gitee, 화웨이 클라우드 등 중국 내 미러는 항상 직접 연결돼요.';

  @override
  String get linuxProxyMode => '방식';

  @override
  String get linuxProxyInherit => '앱 설정 따름';

  @override
  String get linuxProxyDirect => '프록시 사용 안 함';

  @override
  String get linuxProxyManual => '수동';

  @override
  String get linuxProxyHttp => 'HTTP 프록시';

  @override
  String get linuxProxyHttps => 'HTTPS 프록시';

  @override
  String get linuxProxyNoProxy => '프록시 제외 주소';

  @override
  String get linuxProxyUnset => '설정 안 됨';

  @override
  String get linuxProxySameAsHttp => 'HTTP와 동일';

  @override
  String get linuxProxyLoopbackNote => '127.0.0.1은 컴퓨터가 아니라 이 기기를 가리켜요.';

  @override
  String get linuxProxyUrlInvalid => 'http:// 또는 https://로 시작하는 주소를 입력해 주세요(예: http://127.0.0.1:7890)';

  @override
  String get searchKwLinux => 'Linux,터미널,명령줄,CLI,가상 머신,gh,GitHub CLI,python,pip,프록시';

  @override
  String get liveThinking => '생각하는 중';

  @override
  String get liveWorking => '작업하는 중';

  @override
  String get liveJuggling => '서브 에이전트가 돕는 중';

  @override
  String get liveSweeping => '컨텍스트 정리 중';

  @override
  String liveRunsCount(int count) {
    return '채팅 $count개 실행 중';
  }

  @override
  String get liveChipThinking => '생각 중';

  @override
  String get liveChipWorking => '작업 중';

  @override
  String get liveChipJuggling => '협업 중';

  @override
  String get liveChipSweeping => '정리 중';

  @override
  String get liveChipApproval => '확인 대기';

  @override
  String get liveChipQuestion => '답변 대기';

  @override
  String get liveChipDone => '완료';

  @override
  String get liveChipFailed => '오류';

  @override
  String get liveFocusChipThinking => '생각 중';

  @override
  String get liveFocusChipWorking => '작업 중';

  @override
  String get liveFocusChipJuggling => '협업 중';

  @override
  String get liveFocusChipSweeping => '정리 중';

  @override
  String get liveFocusChipApproval => '확인 대기';

  @override
  String get liveFocusChipQuestion => '답변 대기';

  @override
  String get liveFocusChipDone => '완료';

  @override
  String get liveFocusChipFailed => '오류';

  @override
  String get liveApprove => '허용';

  @override
  String get liveDecline => '거부';

  @override
  String get livePublicRunning => 'DSH가 작업 중이에요';

  @override
  String get livePublicWaiting => 'DSH가 확인을 기다리고 있어요';

  @override
  String get livePublicDone => 'DSH 작업이 끝났어요';

  @override
  String get livePublicFailed => 'DSH에 오류가 발생했어요';

  @override
  String get liveSettingsTitle => '실시간 알림';

  @override
  String get liveSettingsSwitch => '실시간 알림 표시';

  @override
  String get liveSettingsSubtitle => '작업 중이거나 확인을 기다리거나 휴대폰을 제어할 때 상태 표시줄, 잠금 화면, 다이내믹 아일랜드에 진행 상황을 표시해요';

  @override
  String get liveSettingsFooter =>
      'Android 16 Live Updates와 HyperOS 포커스 알림 기반: Pixel, OPPO/OnePlus/realme ColorOS 16(Fluid Cloud), 아너 MagicOS 10(Magic Capsule), 샤오미/Redmi HyperOS 3.1+(Super Island) 및 포커스 알림, 삼성 One UI 8+(Now Bar), 글로벌 vivo OriginOS 6을 지원해요.';

  @override
  String get liveUnsupported => '이 시스템에서는 실시간 알림을 지원하지 않아요';

  @override
  String get liveBlockedTitle => '실시간 알림 권한이 꺼져 있어요';

  @override
  String get liveBlockedText => '시스템 설정에서 DSH Go의 \'실시간 알림\'(일부 기기에서는 \'실시간 경고\') 권한을 켜 주세요.';

  @override
  String get liveBlockedTextXiaomi => '시스템 설정에서 DSH Go의 \'실시간 알림\' 또는 \'포커스 알림\'(Super Island)을 켜 주세요.';

  @override
  String get liveBlockedTextOppo => '시스템 설정에서 DSH Go의 \'Fluid Cloud\'(실시간 알림)를 켜 주세요.';

  @override
  String get liveBlockedTextHonor => '시스템 설정에서 DSH Go의 \'Magic Capsule\'(실시간 알림)을 켜 주세요.';

  @override
  String get liveBlockedTextSamsung => '시스템 설정에서 DSH Go의 \'실시간 알림\'(Now Bar)을 켜 주세요.';

  @override
  String get liveChannelBlockedTitle => '실시간 알림 채널이 꺼져 있거나 무음이에요';

  @override
  String get liveChannelBlockedText => '시스템 알림 설정에서 \'실시간 알림\' 채널을 켜고 중요도를 기본 이상으로 설정해 주세요.';

  @override
  String get liveFocusBlockedTitle => 'HyperOS 포커스 알림이 꺼져 있어요';

  @override
  String get liveFocusBlockedText => '시스템 알림 설정에서 DSH Go의 \'포커스 알림\' 또는 \'Super Island\' 권한을 켜 주세요.';

  @override
  String get liveDiagBackendAndroid16 => 'Android 16 Live Updates';

  @override
  String get liveDiagBackendFocus => 'HyperOS 포커스 알림';

  @override
  String get liveDiagBackendBoth => 'Android 16 Live Updates + HyperOS 포커스 알림';

  @override
  String get liveDiagBackendIos => 'ActivityKit 다이내믹 아일랜드';

  @override
  String get liveDiagBackendNone => '시스템 실시간 알림 백엔드가 감지되지 않았어요';

  @override
  String get liveDiagAllowed => '준비됨';

  @override
  String get liveDiagChannelMuted => '채널 꺼짐 또는 무음';

  @override
  String get liveDiagPermissionOff => '권한 꺼짐';

  @override
  String get liveDiagFocusOff => '포커스 알림 꺼짐';

  @override
  String get liveStop => '중지';

  @override
  String get liveStale => '업데이트 일시 중지 · 앱을 열어 확인';

  @override
  String get liveIosSubtitle => '작업 중이거나 확인을 기다릴 때 다이내믹 아일랜드와 잠금 화면에 펫, 진행 상황, 경과 시간을 표시해요';

  @override
  String get liveIosFooter =>
      'iOS 16.2 이상이 필요해요(다이내믹 아일랜드 및 잠금 화면 지원, 잠금 화면에서는 제목 숨김). iOS 17 이상에서는 카드에서 바로 이번 턴을 중지할 수 있으며, 앱이 시스템에 의해 일시 정지되면 \'업데이트 일시 중지\'가 표시돼요.';

  @override
  String get liveIosUnsupported => 'iOS 16.2 이상이 필요해요';

  @override
  String get liveIosBlockedText => '\'설정\' → \'DSH Go\'에서 \'실시간 현황\'을 켜 주세요';

  @override
  String get localeTitle => '언어';

  @override
  String get localeSystem => '시스템 설정';

  @override
  String get localeZh => '简体中文';

  @override
  String get localeEn => 'English';

  @override
  String get localeJa => '日本語';

  @override
  String get localeRu => 'Русский';

  @override
  String get localeEs => 'Español';

  @override
  String get localeKo => '한국어';

  @override
  String get localEnvChooseTitle => 'DSH를 어디에서 실행할까요?';

  @override
  String get localEnvChooseMessage => '나중에 설정에서 바꿀 수 있어요';

  @override
  String localEnvThisPhoneDetail(int storage, int memory) {
    return '저장 공간 약 $storage MB · 메모리 약 $memory MB';
  }

  @override
  String localEnvThisPhoneDetailShort(int memory) {
    return '실행 시 메모리 약 $memory MB';
  }

  @override
  String localEnvLowStorage(int needed) {
    return '저장 공간이 부족해요(약 $needed MB 필요)';
  }

  @override
  String get localEnvRemoteDetail => '컴퓨터나 서버의 DSH에 연결해요';

  @override
  String get localEnvUnavailable => '이 기기에서는 아직 DSH를 로컬로 실행할 수 없어요';

  @override
  String get localEnvUnsupported => '지원되지 않음';

  @override
  String get localEnvRecommended => '추천';

  @override
  String get localEnvInstallTitle => '이 기기에 런타임 설치';

  @override
  String get localEnvInstallMessage => '이 휴대폰에서 직접 DSH를 실행해요';

  @override
  String localEnvFactStorage(int storage) {
    return '저장 공간 약 $storage MB';
  }

  @override
  String localEnvFactMemory(int memory) {
    return '실행 시 메모리 약 $memory MB';
  }

  @override
  String get localEnvUseRemote => '원격 호스트 대신 사용';

  @override
  String get localEnvNotInstalled => '이 기기에 런타임이 설치되지 않았어요';

  @override
  String get localEnvUninstall => '런타임 제거';

  @override
  String get localEnvUninstallHint => '저장 공간 확보';

  @override
  String get localEnvUninstallTitle => '런타임을 제거할까요?';

  @override
  String get localEnvUninstallBody => '이 기기의 채팅, 워크스페이스, 플러그인, 설정, 인터페이스 구성, 스킬이 함께 삭제돼요.';

  @override
  String get localEnvUninstallConfirm => '제거';

  @override
  String get localEnvUninstallFailed => '제거하지 못했어요. 다시 시도해 주세요';

  @override
  String get localEnvPhoneNeedsRuntime => '이 기기에 런타임을 설치한 후 사용할 수 있어요';

  @override
  String get localEnvSignInNeedsRuntime => '이 기기의 로컬 런타임이 필요해요';

  @override
  String get localEnvSignInInstallFirst => '설치하면 바로 로그인할 수 있어요';

  @override
  String get engineStartReopensApp => '엔진은 앱을 열 때마다 한 번만 시작할 수 있어, 다시 시작하면 앱이 새로 열려요.';

  @override
  String get engineReopenFailed => '엔진을 다시 시작하려면 앱을 다시 열어야 해요. 직접 앱을 다시 열어 주세요.';

  @override
  String get engineCapShell => '명령줄';

  @override
  String engineCapShellBuiltin(int count) {
    return '내장 명령 $count개';
  }

  @override
  String get engineCapShellSystem => '시스템';

  @override
  String get engineCapNodeScripts => 'Node 스크립트';

  @override
  String get engineCapMarket => '마켓 플러그인 설치';

  @override
  String get engineCapBackground => '백그라운드 전환 시';

  @override
  String get engineCapMayFreeze => '시스템에 의해 일시 정지될 수 있음';

  @override
  String get engineCapKeepsRunning => '계속 실행됨';

  @override
  String get engineCapYes => '가능';

  @override
  String get engineCapNone => '불가';

  @override
  String get marketInstallRefused => '이 엔진에서는 마켓 플러그인을 설치할 수 없어요';

  @override
  String get localEnvChooseUseTitle => 'DSH Go를 어떻게 사용하고 싶나요?';

  @override
  String get localEnvTavernTitle => '캐릭터와 채팅하기';

  @override
  String get localEnvTavernDetail => 'DeepSeek 대화 이어가기도 여기서 · 별도 설치 없음';

  @override
  String get marketDisclaimerTitle => '플러그인 마켓 위험 안내 및 면책 조항';

  @override
  String get marketDisclaimerBody =>
      '서드파티 플러그인은 각 개발자가 제출하고 유지 관리해요. 마켓에 등록되거나 자동 검사를 통과했다고 해서 DSH Go 공식 추천을 의미하지는 않으며, 플러그인의 보안, 개인정보 보호 또는 호환성을 보장하지 않아요. 플러그인 내부의 외부 링크, 홍보 및 유료 서비스는 DSH Go 공식 서비스가 아니에요.\n\n플러그인은 실행 권한 범위 내에서 인터넷에 연결하거나 원격 콘텐츠를 불러오고, 데이터를 읽거나 수정 및 전송할 수 있어요. 설치하거나 업데이트하기 전에 개발자, 출처, 필요한 권한 및 개인정보 안내를 꼭 확인하세요. 신뢰할 수 없는 플러그인에 비밀번호, API 키 등 민감한 정보를 제공하지 말고, 출처가 불분명한 링크를 통해 로그인하거나 결제하지 마세요.\n\n서드파티 개발자는 관련 법령에 따라 자신의 플러그인 및 서비스에 대한 책임을 져요. 이 안내는 사용자가 법적으로 가지는 권리를 제한하지 않으며, DSH Go가 법령상 부담하는 책임을 면제하지도 않아요. 이상이 발견되면 플러그인을 비활성화하고 프로젝트 피드백 채널을 통해 플러그인 이름, 버전 및 문제 내용을 알려 주세요. 이때 키나 민감 정보가 가려지지 않은 로그는 첨부하지 마세요.';

  @override
  String get marketDisclaimerLeave => '나중에 보기';

  @override
  String get marketDisclaimerAccept => '확인했어요, 마켓 들어가기';

  @override
  String get marketSectionOfficial => '공식';

  @override
  String get marketSectionAdapted => 'DSH Go 최적화';

  @override
  String get marketSectionAll => '전체';

  @override
  String get marketSectionLoading => '불러오는 중…';

  @override
  String get marketSectionFailed => '공식 목록을 불러오지 못했어요';

  @override
  String get marketSectionEmpty => '아직 없어요';

  @override
  String get marketTierOfficial => '공식';

  @override
  String get marketTierAdapted => 'DSH Go 최적화';

  @override
  String get marketRiskMedium => '중간 위험';

  @override
  String get marketRiskHigh => '높은 위험';

  @override
  String get marketFlagInstallScripts => '설치 시 스크립트 실행';

  @override
  String get marketFlagInstallScriptsBody => '설치 중 패키지 내 스크립트(preinstall, install 또는 postinstall)를 자동으로 실행해요';

  @override
  String get marketFlagNativeCode => '네이티브 코드 포함';

  @override
  String get marketFlagNativeCodeBody => '컴파일된 네이티브 파일(.node, binding.gyp 또는 바이너리)이 포함되어 있어 소스를 직접 읽을 수 없어요';

  @override
  String get marketFlagShell => '시스템 명령 실행';

  @override
  String get marketFlagShellBody => '코드에서 시스템 명령(child_process)을 호출해요';

  @override
  String get marketFlagNetwork => '네트워크 연결';

  @override
  String get marketFlagNetworkBody => '코드에서 네트워크 요청(fetch, http, WebSocket)을 보내요';

  @override
  String get marketFlagFilesystem => '워크스페이스 외부 파일 쓰기';

  @override
  String get marketFlagFilesystemBody => '워크스페이스 바깥 경로에 파일을 써요';

  @override
  String get marketFlagObfuscated => '코드 검토 어려움';

  @override
  String get marketFlagObfuscatedBody => '압축되거나 난독화된 대용량 파일이 있어 동작을 파악하기 어려워요';

  @override
  String get marketFlagNotAdapted => 'DSH Go 미최적화';

  @override
  String get marketFlagNotAdaptedBody => 'DSH Go 네이티브 프로토콜을 선언하지 않아 앱 내 네이티브 화면이 없어요';

  @override
  String get marketFlagOtherBody => '자동 검사에서 보고된 기타 항목이에요';

  @override
  String get marketChecksTitle => '자동 검사';

  @override
  String get marketChecksClean => '위험 요소가 발견되지 않았어요';

  @override
  String get marketChecksNote => '자동 검사에서 감지된 항목이 있다고 해서 악성 플러그인을 뜻하지는 않아요';

  @override
  String marketCheckedOn(String date) {
    return '$date 검사됨';
  }

  @override
  String marketScreenshot(int index) {
    return '스크린샷 $index';
  }

  @override
  String marketRiskConfirmTitle(String name) {
    return '\'$name\'에서 위험 요소가 발견됐어요';
  }

  @override
  String get marketRiskConfirmAction => '그래도 설치';

  @override
  String get marketPinnedVersion => '고정 버전';

  @override
  String get marketRequiresApp => 'DSH Go 필요';

  @override
  String marketNeedsApp(String version) {
    return 'DSH Go $version 이상 버전이 필요해요';
  }

  @override
  String get marketUpdateAvailable => '업데이트 있음';

  @override
  String get marketBlockedTitle => '이 버전은 배포가 중단됐어요';

  @override
  String marketBlockedMessage(String version) {
    return '설치된 $version 버전이 플러그인 마켓에서 배포 중단됐어요. 제거하는 것을 권장해요';
  }

  @override
  String get marketBlockedRow => '배포 중단된 버전이에요. 제거를 권장해요';

  @override
  String get marketBlockedBadge => '배포 중단';

  @override
  String get marketVerifying => '버전 확인 중…';

  @override
  String get marketMismatchTitle => '버전 검증 불일치';

  @override
  String marketMismatchMessage(String version) {
    return 'npm의 $version 패키지가 플러그인 마켓에서 검사한 것과 일치하지 않아 설치를 중단했어요';
  }

  @override
  String get marketSubmit => '플러그인 등록';

  @override
  String get marketSubmitHint => 'GitHub에서 제출하면 자동 검사 통과 후 등록돼요';

  @override
  String marketLinkNotFound(String name) {
    return '플러그인 마켓에서 \'$name\' 항목을 찾을 수 없어요';
  }

  @override
  String get marketVerificationUnavailableTitle => '지금은 버전을 확인할 수 없어요';

  @override
  String get marketVerificationUnavailableBody => 'npm에서 버전 무결성 정보를 받아오지 못해 설치를 시작하지 않았어요. 네트워크를 확인한 뒤 다시 시도해 주세요.';

  @override
  String marketCombinedCount(int count) {
    return '플러그인 $count개';
  }

  @override
  String get marketViewOfficial => 'DSH Go 마켓';

  @override
  String get marketViewCommunity => '커뮤니티 목록';

  @override
  String get marketAllCategories => '전체 카테고리';

  @override
  String get marketResetFilters => '필터 초기화';

  @override
  String get marketNoFilteredPlugins => '조건에 맞는 플러그인이 없어요';

  @override
  String get marketSourcePro => 'DSH Market Pro';

  @override
  String get marketSourceDshfind => 'dshfind';

  @override
  String get marketSwitchSource => '소스 전환';

  @override
  String get marketSourceNotePro =>
      'Bruce Van이 MIT 라이선스로 운영하는 서드파티 커뮤니티 목록이에요. DSH Go 공식 서비스가 아니며, 등록이 보안 검사를 의미하지는 않아요.';

  @override
  String get marketSourceNoteDshfind => 'dshfind에서 제공하는 서드파티 커뮤니티 목록이에요. DSH Go 공식 서비스가 아니며, 등록이 보안 검사를 의미하지는 않아요.';

  @override
  String get marketOfficialEmpty => '공식 마켓에 등록된 플러그인이 아직 없어요';

  @override
  String get marketTagsTitle => '태그';

  @override
  String get marketFeaturesTitle => 'DSH Go 지원 기능';

  @override
  String get marketFeatureNativeSlots => '네이티브 슬롯';

  @override
  String get marketFeatureNativeCards => '네이티브 카드';

  @override
  String get marketFeatureMedia => '미디어 생성';

  @override
  String get marketFeatureSettingsPage => '네이티브 설정';

  @override
  String get marketGitBadge => 'Git';

  @override
  String get marketGitInstallNote => '이 플러그인은 Git 저장소에서 설치되며, 설치 시 GitHub 연결이 필요해요.';

  @override
  String get marketSortLabel => '정렬';

  @override
  String get marketSortDefault => '기본';

  @override
  String get marketSortTrending => '인기';

  @override
  String get marketSortDownloads => '설치순';

  @override
  String get marketSortLikes => '좋아요순';

  @override
  String get marketSortNewest => '최신순';

  @override
  String get marketStatsDownloads => '설치';

  @override
  String get marketStatsLikes => '좋아요';

  @override
  String get marketLikeAction => '좋아요';

  @override
  String get marketLikedAction => '좋아요됨';

  @override
  String get marketLikeRateLimited => '요청이 너무 잦아요. 잠시 후 다시 시도해 주세요';

  @override
  String get marketLikeFailed => '저장하지 못했어요. 잠시 후 다시 시도해 주세요';

  @override
  String get marketReactionsTitle => '사용자 반응';

  @override
  String get marketReactionsHint => '최대 2개 선택';

  @override
  String get marketReactionsLimitNotice => '최대 2개까지 선택할 수 있어요';

  @override
  String get marketReactionStable => '안정적';

  @override
  String get marketReactionAdapted => '뛰어난 최적화';

  @override
  String get marketReactionUseful => '실용적';

  @override
  String get marketReactionCute => '예쁜 디자인';

  @override
  String get marketReactionPolished => '높은 완성도';

  @override
  String get marketReactionFun => '재미있음';

  @override
  String get mcpAddTitle => 'MCP 서버 추가';

  @override
  String get mcpImport => 'Codex / Claude Code에서 가져오기';

  @override
  String get mcpOff => '꺼짐';

  @override
  String get mcpUnrecognized => '인식할 수 없는 설정이에요. 호스트에서만 수정할 수 있어요';

  @override
  String get mcpNotEditable => '이 서버는 커넥터가 제공하므로 여기서 수정할 수 없어요';

  @override
  String get mcpEnableFailed => '커넥터 플러그인을 켜지 못했어요';

  @override
  String get mcpUnsupported => '이 호스트의 DSH에서는 여기서 MCP 서버를 관리할 수 없어요';

  @override
  String get mcpChangedElsewhere => '이 서버가 방금 다른 곳에서 변경됐어요. 닫고 다시 연 뒤 수정해 주세요';

  @override
  String get mcpConflict => '서버 목록이 방금 변경됐어요. 다시 시도해 주세요';

  @override
  String get mcpSignIn => '로그인';

  @override
  String get mcpNameHint => '영문자, 숫자, - 또는 _만 사용 가능 (최대 32자)';

  @override
  String get mcpNameFixed => '저장한 뒤에는 이름을 변경할 수 없어요';

  @override
  String get mcpNameRequired => '이름을 입력해 주세요';

  @override
  String get mcpTransport => '연결 방식';

  @override
  String get mcpTransportHttp => '원격 URL';

  @override
  String get mcpTransportStdio => '로컬 명령어';

  @override
  String get mcpCommandHelp => '명령어는 샌드박스 밖에서 사용자 권한으로 호스트에서 실행돼요';

  @override
  String get mcpUrl => 'URL';

  @override
  String get mcpUrlRequired => '서버 URL을 입력해 주세요';

  @override
  String get mcpHeaders => '요청 헤더';

  @override
  String get mcpHeaderAdd => '헤더 추가';

  @override
  String get mcpCommand => '명령어';

  @override
  String get mcpCommandRequired => '명령어를 입력해 주세요';

  @override
  String mcpArg(int index) {
    return '인수 $index';
  }

  @override
  String get mcpArgAdd => '인수 추가';

  @override
  String get mcpEnv => '환경 변수';

  @override
  String get mcpEnvAdd => '환경 변수 추가';

  @override
  String get mcpCwd => '작업 디렉터리';

  @override
  String get mcpCwdHint => '비워 두면 호스트 기본 디렉터리를 사용해요';

  @override
  String get mcpRowValue => '값';

  @override
  String get mcpRowSecret => '시크릿';

  @override
  String get mcpRowSecretHelp => '시크릿으로 표시한 값은 호스트 자격 증명에 저장되고 설정에는 참조만 남아요';

  @override
  String get mcpSecretKept => '저장됨 (비워 두면 유지)';

  @override
  String get mcpAuth => '인증';

  @override
  String get mcpAuthNone => '없음';

  @override
  String get mcpAuthToken => '토큰';

  @override
  String get mcpToken => 'Bearer 토큰';

  @override
  String get mcpTokenRequired => '토큰을 입력해 주세요';

  @override
  String get mcpClientId => 'Client ID (선택)';

  @override
  String get mcpScope => 'Scope (선택)';

  @override
  String get mcpOAuthHelp => '저장하고 켠 뒤 바로 이 페이지에서 로그인하세요';

  @override
  String get mcpInheritedNote => '플러그인이 추가한 서버예요. 수정하거나 끌 수는 있지만 삭제할 수 없어요';

  @override
  String get mcpDelete => '서버 삭제';

  @override
  String mcpDeleteTitle(String name) {
    return '\'$name\' 서버를 삭제할까요?';
  }

  @override
  String get mcpDeleteBody => '저장된 시크릿과 OAuth 권한도 함께 삭제돼요';

  @override
  String get mcpProblemNameInvalid => '이름은 영문자, 숫자, - 및 _만 사용할 수 있으며 최대 32자까지 가능해요';

  @override
  String get mcpProblemNameTaken => '같은 이름의 서버가 이미 있어요 (대소문자, - 및 _는 구분하지 않아요)';

  @override
  String get mcpProblemUrlInvalid => 'URL은 http:// 또는 https://로 시작해야 해요';

  @override
  String get mcpProblemRowKeyMissing => '모든 행에 이름을 입력해야 해요';

  @override
  String get mcpProblemRowKeyReserved => '이름으로 __jsExpr은 사용할 수 없어요';

  @override
  String get mcpProblemRowKeyDuplicate => '이름이 중복된 행이 있어요 (대소문자, - 및 _는 구분하지 않아요)';

  @override
  String get mcpProblemRowSecretMissing => '시크릿으로 표시한 행에는 값을 입력해야 해요';

  @override
  String get mcpProblemAuthorizationHeader => '토큰이나 OAuth를 사용할 때는 Authorization 헤더를 추가하지 마세요';

  @override
  String get mcpProblemNameOAuth => 'OAuth를 사용할 때는 영문 소문자, 숫자, -만 사용할 수 있으며 문자로 시작해야 해요';

  @override
  String get mcpImportTitle => 'MCP 서버 가져오기';

  @override
  String get mcpImportNote => '이름과 URL 또는 명령어만 가져와요. 헤더, 토큰, OAuth, 환경 변수는 가져온 뒤 각 서버에서 설정하세요';

  @override
  String mcpImportMissing(String path) {
    return '파일을 찾을 수 없어요: $path';
  }

  @override
  String mcpImportUnreadable(String path) {
    return '이 파일을 읽을 수 없어요: $path';
  }

  @override
  String get mcpImportEmpty => '가져올 MCP 서버가 없어요';

  @override
  String mcpImportAction(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count개 가져오기', zero: '가져오기');
    return '$_temp0';
  }

  @override
  String mcpImportDone(int count) {
    return '서버 $count개를 가져왔어요';
  }

  @override
  String get mcpImportDisabled => '원본 도구에서 꺼져 있음';

  @override
  String mcpImportProject(String project) {
    return '프로젝트 $project 전용';
  }

  @override
  String get mcpImportImported => '가져옴';

  @override
  String get mcpImportSkipped => '건너뜀: 읽은 뒤에 설정이 변경됐어요';

  @override
  String mcpImportFailedItem(String message) {
    return '완료하지 못했어요: $message';
  }

  @override
  String get mcpBlockedAppEntry => 'Codex 앱이 제공하는 항목이라 Codex에서만 실행할 수 있어요';

  @override
  String get mcpBlockedTemplate => 'DSH에서 유지할 수 없는 \${…} 표현식이 포함되어 있어요';

  @override
  String get mcpBlockedDirectory => '해당 프로젝트 폴더가 더 이상 존재하지 않아요';

  @override
  String mcpBlockedTransport(String detail) {
    return '$detail 연결 방식은 지원하지 않아요';
  }

  @override
  String mcpBlockedEnvironment(String detail) {
    return '이 호스트가 아니라 Codex 환경 \'$detail\'에서 실행돼요';
  }

  @override
  String mcpBlockedEntry(String detail) {
    return '\'$detail\' 설정이 비어 있거나 사용할 수 없어요';
  }

  @override
  String mcpBlockedNameTaken(String detail) {
    return '기존 서버 \'$detail\'와(과) 이름이 같아요';
  }

  @override
  String get mcpBlockedDraft => 'DSH가 이 설정을 허용하지 않아요:';

  @override
  String get connectorsOfficial => '공식 커넥터';

  @override
  String get connectorFeishu => 'Feishu';

  @override
  String get connectorWecom => 'WeCom';

  @override
  String get connectorDingtalk => 'DingTalk';

  @override
  String get connectorTencentMeeting => '텐센트 미팅';

  @override
  String get connectorTencentDocs => '텐센트 문서';

  @override
  String get connectorFeishuHint => '대화에서 Feishu 문서, 메시지 및 기타 승인된 기능을 사용해요';

  @override
  String get connectorWecomHint => '대화에서 WeCom 문서, 일정, 회의, 할 일 및 메시지를 사용해요';

  @override
  String get connectorDingtalkHint => '대화에서 DingTalk 일정, 할 일, 문서, AI 테이블, 그룹 채팅 및 연락처를 사용해요';

  @override
  String get connectorTencentMeetingHint => '대화에서 텐센트 미팅의 회의, 녹화, 회의록 및 보고서를 사용해요';

  @override
  String get connectorNotionHint => '대화에서 Notion 페이지, 데이터베이스 및 기타 승인된 콘텐츠를 사용해요';

  @override
  String get connectorTencentDocsHint => '대화에서 접근 권한이 있는 텐센트 문서 콘텐츠를 사용해요';

  @override
  String get connectorLinearHint => '대화에서 Linear 이슈, 프로젝트 및 댓글을 사용해요';

  @override
  String connectorStillRemoving(String title) {
    return '\'$title\' 제거가 아직 진행 중이에요. 완료된 뒤에 다시 설치해 주세요';
  }

  @override
  String get mcpHostAdd => '호스트 설정에 추가';

  @override
  String get mcpHostAddHint => '도구 로딩 방식, 시간 초과 및 자동 재연결을 설정할 수 있어요';

  @override
  String get mcpHostHint => '호스트 설정에 기록되는 MCP 서버예요. 변경 사항이 즉시 적용돼요.';

  @override
  String get mcpHostPlainValues => '헤더와 환경 변수는 자격 증명 저장소가 아니라 호스트 설정에 그대로 저장돼요. 토큰은 \'MCP 서버 추가\'를 사용해 주세요.';

  @override
  String get mcpHeaderLines => '한 줄에 하나씩, 이름: 값';

  @override
  String get mcpArgs => '인수';

  @override
  String get mcpArgLines => '한 줄에 인수 하나씩';

  @override
  String get mcpEnvLines => '한 줄에 하나씩, 이름=값';

  @override
  String get mcpToolLoading => '도구 로딩';

  @override
  String get mcpToolLoadingEager => '시작 시 모두 로드';

  @override
  String get mcpToolLoadingOnDemand => '필요할 때 로드';

  @override
  String get mcpToolLoadingHint => '도구가 많은 서버에는 \'필요할 때 로드\'가 적합해요. 모델이 먼저 목록만 보고 사용할 때 도구를 불러와요.';

  @override
  String get mcpTimeouts => '시간 초과 (초)';

  @override
  String get mcpDefaultsHint => '비워 두면 입력창에 흐리게 표시된 기본값을 사용해요.';

  @override
  String get mcpTimeoutToolCall => '도구 호출당';

  @override
  String get mcpTimeoutStartup => '시작';

  @override
  String get mcpTimeoutClose => '종료';

  @override
  String get mcpReconnect => '자동 재연결';

  @override
  String get mcpReconnectOn => '연결이 끊기면 자동으로 재연결';

  @override
  String get mcpReconnectAttempts => '최대 재시도 횟수';

  @override
  String get mcpReconnectFirst => '첫 대기 시간 (초)';

  @override
  String get mcpReconnectLongest => '최대 대기 시간 (초)';

  @override
  String get mcpUseOAuth => 'OAuth로 로그인';

  @override
  String get mcpHostOAuthHelp => '여기서는 OAuth 옵션만 설정해요. 앱에서 로그인하려면 \'MCP 서버 추가\'로 이 서버를 추가해 주세요';

  @override
  String get mcpOAuthRequestTimeout => '요청 시간 초과 (초)';

  @override
  String get mcpOAuthWait => '권한 승인 대기 (초)';

  @override
  String get mcpOpenAuthorization => '권한 승인 페이지 열기';

  @override
  String get mcpHostInherited => '호스트 기본 설정에 포함된 서버예요. 수정하거나 끌 수는 있지만 삭제할 수 없어요';

  @override
  String get mcpHostDeleteBody => '호스트 설정에서 삭제돼요. 저장된 OAuth 권한은 그대로 유지돼요';

  @override
  String get mcpWholeNumber => '재시도 횟수는 0보다 큰 정수를 입력해야 해요';

  @override
  String get mcpPositiveSeconds => '시간은 0보다 큰 초 단위로 입력해야 해요';

  @override
  String get mcpSecondsTooLong => '시간이 너무 길어요. 최대 약 24일까지 설정할 수 있어요';

  @override
  String get mcpAdvanced => '고급';

  @override
  String get mcpAdvancedHint => '도구 로딩, 시간 초과 및 자동 재연결';

  @override
  String get mcpAdvancedUnavailable => '지금은 이 설정을 변경할 수 없어요. 서버가 실행 중이 아니거나 이 호스트에서 아직 지원하지 않아요.';

  @override
  String get mcpAdvancedReadOnly => '이 호스트에서는 앱에서 이 설정을 볼 수만 있고 변경할 수 없어요.';

  @override
  String get mcpReconnectOrder => '첫 대기 시간은 최대 대기 시간보다 길 수 없어요';

  @override
  String get mediaGenerateTile => '생성';

  @override
  String get mediaAiGenerated => 'AI 생성';

  @override
  String mediaCostEstimate(String amount) {
    return '약 $amount';
  }

  @override
  String mediaSavedCount(int count) {
    return '사진에 $count장 저장했어요';
  }

  @override
  String get mediaRegenerate => '다시 생성';

  @override
  String get mediaCopyPrompt => '프롬프트 복사';

  @override
  String get mediaFileGone => '파일을 찾을 수 없어요';

  @override
  String get mediaKindImage => '이미지';

  @override
  String get mediaKindVideo => '동영상';

  @override
  String get mediaTitleImage => '이미지 생성';

  @override
  String get mediaTitleVideo => '동영상 생성';

  @override
  String get mediaOpenElsewhere => '다른 앱에서 열기';

  @override
  String get mediaShowInFiles => '파일에서 보기';

  @override
  String get mediaGenerating => '생성 중';

  @override
  String mediaGeneratingProgress(String progress) {
    return '생성 중 · $progress';
  }

  @override
  String get mediaCancelled => '취소됨';

  @override
  String get mediaNotGenerated => '생성되지 않음';

  @override
  String mediaPartial(int done, int total) {
    return '$done / $total장';
  }

  @override
  String mediaCount(int count) {
    return '$count장';
  }

  @override
  String mediaSeconds(int seconds) {
    return '$seconds초';
  }

  @override
  String mediaImageOf(int index, int count) {
    return '총 $count장 중 $index번째';
  }

  @override
  String mediaPageOf(int index, int count) {
    return '$index / $count';
  }

  @override
  String get mediaErrorPolicyInput => '설명이 콘텐츠 정책 검토를 통과하지 못했어요';

  @override
  String get mediaErrorPolicyOutput => '생성 결과가 콘텐츠 정책 검토를 통과하지 못했어요';

  @override
  String get mediaErrorAuth => '서비스가 승인되지 않았어요';

  @override
  String get mediaErrorBalance => '잔액이 부족해요';

  @override
  String get mediaErrorQuota => '오늘의 한도를 모두 사용했어요';

  @override
  String get mediaErrorUnavailable => '서비스를 일시적으로 사용할 수 없어요';

  @override
  String get mediaErrorExpired => '결과가 만료되었어요';

  @override
  String get mediaErrorGeneric => '생성하지 못했어요';

  @override
  String get mediaVary => '변형';

  @override
  String get mediaEdit => '편집';

  @override
  String get mediaRevise => '수정';

  @override
  String get mediaUpscale => '업스케일';

  @override
  String get mediaMakeVideo => '동영상으로 만들기';

  @override
  String get mediaDetailModel => '모델';

  @override
  String get mediaDetailSize => '크기';

  @override
  String get mediaDetailCost => '비용';

  @override
  String get mediaDetailProvenance => '출처 표시';

  @override
  String get mediaDetailFile => '파일';

  @override
  String mediaOriginalPrompt(String text) {
    return '원본 프롬프트: $text';
  }

  @override
  String get mediaProvenanceC2pa => 'C2PA';

  @override
  String get mediaProvenanceImplicit => '내장 메타데이터';

  @override
  String get mediaProvenanceVisible => '표시 워터마크';

  @override
  String get mediaModeExit => '생성 모드 종료';

  @override
  String mediaModeLabel(String summary) {
    return '생성 설정: $summary';
  }

  @override
  String get mediaParamModel => '모델';

  @override
  String get mediaParamAspect => '비율';

  @override
  String get mediaParamCount => '수량';

  @override
  String get mediaParamQuality => '화질';

  @override
  String get mediaParamDuration => '길이';

  @override
  String get mediaQualityAuto => '자동';

  @override
  String get mediaQualityStandard => '표준';

  @override
  String get mediaQualityHigh => '고화질';

  @override
  String get mediaQuality4k => '4K';

  @override
  String get mediaQualityLevelLow => '낮음';

  @override
  String get mediaQualityLevelMedium => '보통';

  @override
  String get mediaQualityLevelHigh => '높음';

  @override
  String get mediaModelPick => '선택';

  @override
  String get mediaPickModelFirst => '먼저 모델을 선택해 주세요';

  @override
  String mediaPricePerImage(String price) {
    return '$price / 장';
  }

  @override
  String mediaPricePerSecond(String price) {
    return '$price / 초';
  }

  @override
  String get mediaManageModels => '관리';

  @override
  String get mediaHintImage => '원하는 이미지를 설명해 보세요…';

  @override
  String get mediaHintVideo => '장면과 카메라 구도를 설명해 보세요…';

  @override
  String get mediaHintEdit => '어떻게 바꾸고 싶나요…';

  @override
  String get mediaFirstFrame => '첫 프레임';

  @override
  String get mediaLastFrame => '마지막 프레임';

  @override
  String get mediaNoLastFrame => '이 모델은 마지막 프레임을 지원하지 않아요';

  @override
  String get mediaNoRefs => '이 모델은 참고 이미지를 지원하지 않아요';

  @override
  String mediaRefLimit(int count) {
    return '참고 이미지 최대 $count장';
  }

  @override
  String get mediaNoDescription => '먼저 원하는 장면을 입력해 주세요';

  @override
  String get mediaDescriptionTooLong => '설명이 너무 길어요. 조금 줄여서 다시 생성해 주세요';

  @override
  String get mediaInstallTitle => '이미지 및 동영상';

  @override
  String get mediaInstallBody => '이 호스트에 아직 이미지 및 동영상 플러그인이 없어요';

  @override
  String get mediaInstallAction => '이 호스트에 설치';

  @override
  String get mediaUnavailableTitle => '생성 모드를 사용할 수 없어요';

  @override
  String get mediaUnavailableBody => '이 호스트의 이미지 및 동영상 플러그인 버전이 호환되지 않아요. 채팅에서 직접 원하는 장면을 설명할 수는 있어요.';

  @override
  String get mediaUnavailableAction => '플러그인 관리';

  @override
  String get mediaSettingsTitle => '이미지 및 동영상';

  @override
  String get searchKwMediaGeneration => '이미지 생성,그림 생성,텍스트 투 이미지,동영상 생성,비디오 생성,AI 그림,사진 생성,영상 생성,media,image,video';

  @override
  String get mediaSettingsDefaults => '기본값';

  @override
  String get mediaSettingsLegacyDefault => '이전 공통 기본값';

  @override
  String get mediaSettingsLegacyDefaultHint => '0.2.x 설정이며, 이미지와 동영상에 개별 기본값이 없을 때 사용해요';

  @override
  String get mediaSettingsLegacyDefaultStale => '가리키는 서비스를 더 이상 사용할 수 없어요. 생성 오류를 피하려면 지워주세요';

  @override
  String get mediaSettingsLegacyDefaultClear => '이전 공통 기본값 지우기';

  @override
  String get mediaSettingsDefaultModel => '기본 모델';

  @override
  String get mediaSettingsDefaultFooterLegacy => '이전 버전 플러그인은 기본 모델을 하나만 지원해요. 플러그인을 업데이트하면 이미지와 동영상을 따로 설정할 수 있어요.';

  @override
  String get mediaSettingsDefaultsFooter => '이미지와 동영상의 기본 모델을 각각 선택하세요. 비워두면 사용 가능한 첫 번째 모델을 자동으로 사용해요.';

  @override
  String get mediaSettingsNoVideoModels => '이 호스트의 카탈로그에 아직 동영상 모델이 없어요';

  @override
  String get mediaSettingsServices => '서비스';

  @override
  String get mediaSettingsAddService => '서비스 추가';

  @override
  String get mediaSettingsAddServiceHint => '제공업체 프리셋으로 시작하면 주소, 프로토콜, 모델이 자동으로 채워져요';

  @override
  String mediaSettingsServiceLimit(int count) {
    return '최대 $count개 서비스';
  }

  @override
  String get mediaSettingsNoServices => '아직 서비스가 없어요. 제공업체를 추가하면 이미지나 동영상 생성을 시작할 수 있어요.';

  @override
  String get mediaSettingsNoModels => '선택된 모델 없음';

  @override
  String get mediaSettingsKeyMissing => 'API 키 미설정';

  @override
  String get mediaSettingsCatalogMissing =>
      '이 호스트의 플러그인에서 모델 카탈로그를 제공하지 않아요. 기존 서비스는 편집할 수 있지만 새 서비스 추가나 기본 모델 선택은 아직 할 수 없어요.';

  @override
  String get mediaSettingsCatalogBroken =>
      '모델 카탈로그를 읽을 수 없어요(버전이 호환되지 않을 수 있어요). 기존 서비스는 편집할 수 있지만 새 서비스 추가나 기본 모델 선택은 아직 할 수 없어요.';

  @override
  String get mediaSettingsCatalogEmpty => '모델 카탈로그에 아직 모델이 없어요. 기존 서비스는 편집할 수 있지만 새 서비스 추가나 기본 모델 선택은 아직 할 수 없어요.';

  @override
  String get mediaSettingsNoPresets => '카탈로그에 아직 추가할 수 있는 서비스가 없어요.';

  @override
  String get mediaSettingsLimits => '요청 한도';

  @override
  String get mediaSettingsLimitsHint => '단일 요청의 이미지 수와 바이트 수를 제한해요. 기본값은 플러그인의 최대 한도예요';

  @override
  String get mediaSettingsMaxImages => '요청당 이미지 수';

  @override
  String get mediaSettingsMaxImageBytes => '원본 이미지당 최대 바이트';

  @override
  String get mediaSettingsMaxResponseBytes => '서비스 응답 최대 바이트';

  @override
  String get mediaSettingsMaxTotalImageBytes => '요청당 이미지 총 최대 바이트';

  @override
  String get mediaSettingsMaxVideoBytes => '원본 동영상 최대 바이트';

  @override
  String get mediaSettingsBudget => '비용 보호';

  @override
  String get mediaSettingsDailyBudget => '일일 예산 (CNY)';

  @override
  String get mediaSettingsDailyBudgetHint => '상하이 날짜 기준으로 초기화되며, 한도에 도달하면 생성이 일시 중지돼요';

  @override
  String get mediaSettingsUnknownPriceHold => '가격 미확인 시 요청당 보류 금액 (CNY)';

  @override
  String get mediaSettingsUnknownPriceHoldHint => '요청마다 임시로 잡아두는 금액이며 제공업체의 청구 상한은 아니에요';

  @override
  String get mediaSettingsApiKey => 'API 키';

  @override
  String get mediaSettingsReuseKey => '키 재사용';

  @override
  String get mediaSettingsReuseKeyHint => '같은 제공업체의 이미지와 동영상 서비스가 API 키를 공유하므로 다시 입력하지 않아도 돼요.';

  @override
  String get mediaSettingsReuseKeyNone => '같은 제공업체의 다른 서비스가 아직 없어요.';

  @override
  String get mediaSettingsReuseKeyShared => '공유 중';

  @override
  String get mediaSettingsModels => '모델';

  @override
  String get mediaSettingsModelsEmpty => '카탈로그에 이 프로토콜을 지원하는 모델이 없어요';

  @override
  String get mediaSettingsModelKeepOne => '모델을 최소 하나 이상 유지해 주세요';

  @override
  String get mediaSettingsModelMissing => '카탈로그에 없음';

  @override
  String get mediaSettingsAdvanced => '고급';

  @override
  String get mediaSettingsBaseUrl => 'API 기본 URL';

  @override
  String get mediaSettingsBaseUrlInvalid => '주소는 https://로 시작해야 해요';

  @override
  String get mediaSettingsProvider => '제공업체 ID';

  @override
  String get mediaSettingsKeyRef => '자격 증명 이름';

  @override
  String get mediaSettingsKeyRefInvalid => '영문자, 숫자, 밑줄(_)만 사용할 수 있어요';

  @override
  String get mediaSettingsResponseFormat => '응답 형식';

  @override
  String get mediaSettingsResponseFormatAuto => '프로토콜 기준';

  @override
  String get mediaSettingsServiceId => '서비스 ID';

  @override
  String get mediaSettingsServiceGone => '이 서비스가 더 이상 존재하지 않아요';

  @override
  String get mediaSettingsServiceGoneBody => '다른 곳에서 삭제되었을 수 있어요. 이전 화면으로 돌아가 다시 추가할 수 있어요.';

  @override
  String get mediaSettingsDelete => '서비스 삭제';

  @override
  String mediaSettingsDeleteTitle(String name) {
    return '\'$name\' 삭제할까요?';
  }

  @override
  String get mediaSettingsDeleteBody => '이 호스트의 서비스 항목만 삭제되며 API 키는 유지돼요. 이 서비스를 가리키는 기본 모델 설정도 함께 지워져요.';

  @override
  String get mediaSettingsNoImageModels => '카탈로그에 아직 이미지 모델이 없어요';

  @override
  String get mediaSettingsNoAvailableService => '사용 가능한 서비스가 아직 없어요(서비스를 추가하고 키를 입력해 주세요)';

  @override
  String get mediaSettingsNoImageService => '사용 가능한 이미지 서비스가 아직 없어요(서비스를 추가하고 키를 입력해 주세요)';

  @override
  String get mediaSettingsNoVideoService => '사용 가능한 동영상 서비스가 아직 없어요(서비스를 추가하고 키를 입력해 주세요)';

  @override
  String get mediaSettingsKeyExternal => '다른 설정에서 관리하며 여기서는 참조만 해요';

  @override
  String get mediaSettingsEnabledHint => '끄면 이 서비스로 생성하지 않아요';

  @override
  String get mediaConfigKeySaved => '저장됨 · 미검증';

  @override
  String get mediaConfigKeyUnknown => '상태 알 수 없음';

  @override
  String get mediaConfigKeyNote => '키 상태는 호스트 기준이에요. 저장했다고 해서 자격 증명이나 모델 권한이 검증된 것은 아니에요.';

  @override
  String mediaConfigConsumers(String services) {
    return '이 키를 공유하는 서비스: $services. 키를 수정하거나 삭제하면 모두 영향을 받으며, 호스트의 다른 연동에서도 사용 중일 수 있어요.';
  }

  @override
  String get mediaConfigCheck => '저장된 구성 확인';

  @override
  String get mediaConfigCheckNote =>
      '로컬 구성만 검사하며 네트워크 요청이나 비용이 발생하지 않아요.\n\n키, 연결 상태, 잔액, 모델 권한, 지역은 검증하지 않으며 최종 적용 여부는 호스트 기준이에요.';

  @override
  String get mediaConfigCheckReady => '로컬 구성에 문제가 없어요';

  @override
  String get mediaConfigCheckMissingKey => '호스트에서 저장된 키가 아직 보고되지 않았어요.';

  @override
  String get mediaConfigCheckModels => '모델이 선택되지 않았거나 일부 모델이 카탈로그에 없거나 프로토콜이 일치하지 않아요.';

  @override
  String get mediaConfigCheckDisabled => '이 서비스가 꺼져 있어요.';

  @override
  String get mediaConfigUrlInvalid => '호스트 이름이 포함된 HTTPS API 기본 URL을 입력해 주세요(자격 증명, 쿼리 매개변수, # 프래그먼트, 공백 제외).';

  @override
  String get mediaConfigUrlEndpoint => '전체 요청 경로로 보여요. API 기본 URL만 입력하면 호스트가 나머지 경로를 자동으로 붙여줘요.';

  @override
  String get mediaConfigUrlRoot => '이 프로토콜은 API 경로 없이 도메인 루트 주소(https://호스트명)만 필요해요.';

  @override
  String get mediaConfigUrlHint => '전체 생성 경로가 아닌 API 기본 URL을 입력해 주세요. OpenAI 호환 서비스는 접두사(예: /v1)를 유지하세요.';

  @override
  String get mediaConfigPreview => '생성 요청 미리보기';

  @override
  String get mediaConfigPreviewNote => '생성 요청만 미리 보며(편집 및 상태 조회는 다른 경로를 사용할 수 있어요), 연결 여부나 호스트 승인을 보장하지 않아요.';

  @override
  String get mediaConfigPreviewUnavailable => '이 호스트 카탈로그에서 요청 경로를 제공하지 않아요.';

  @override
  String get mediaConfigTargetTitle => '다른 대상에 이 키를 사용할까요?';

  @override
  String mediaConfigTargetBody(String before, String after) {
    return '대상이 $before에서 $after(으)로 바뀌며, 이후 요청에서 선택한 키가 새 주소로 전송될 수 있어요.\n\n신뢰하는 대상인 경우에만 계속하세요. 최종 검증은 호스트에서 수행해요.';
  }

  @override
  String get mediaConfigTargetConfirm => '대상 신뢰 후 계속';

  @override
  String get mediaVideoLoading => '동영상을 불러오는 중…';

  @override
  String get mediaVideoCannotPlay => '앱 내에서 이 동영상을 재생할 수 없어요. 다시 시도하거나 다른 앱에서 열어주세요.';

  @override
  String get mediaVideoUnsupported => '이 버전에서는 앱 내 동영상 재생을 지원하지 않아요. 앨범에 저장하거나 다른 앱에서 열어주세요.';

  @override
  String get mediaVideoPlay => '재생';

  @override
  String get mediaVideoPause => '일시 중지';

  @override
  String get mediaVideoSaveFailed => '동영상을 저장하지 못했어요. 다시 시도해 주세요.';

  @override
  String get mediaImageLoading => '이미지를 불러오는 중';

  @override
  String get mediaImageReload => '다시 불러오기';

  @override
  String get mediaImageReloadHint => '파일만 다시 읽으며 새로 생성하거나 요금이 청구되지 않아요';

  @override
  String get mediaVideoNoPoster => '탭하여 동영상 재생';

  @override
  String mediaSavedFilesCount(int count) {
    return '앨범에 파일 $count개를 저장했어요';
  }

  @override
  String get modeSheetTitle => '모드';

  @override
  String get modeKeyTooltip => '모드 전환';

  @override
  String get modeWork => '작업';

  @override
  String get modeWorkSubtitle => 'DSH와 함께 작업하기';

  @override
  String get modeCompanionShort => '컴패니언';

  @override
  String get modeTavernSubtitle => '캐릭터 카드를 불러와 이야기를 시작해요';

  @override
  String get modeStartup => '시작 시 열기';

  @override
  String get plugslotsSurfaceSettingsItems => '설정 항목';

  @override
  String get plugslotsSurfaceChatHeaderActions => '채팅 상단 버튼';

  @override
  String get plugslotsSurfaceEmptyStateStarters => '새 대화 추천';

  @override
  String get plugslotsSurfaceQuickPanelEntries => '빠른 패널 항목';

  @override
  String get plugslotsSurfaceDrawerShortcuts => '사이드바 바로가기';

  @override
  String get plugslotsSurfaceDrawerSessionBadge => '대화 목록 배지';

  @override
  String get plugslotsSurfaceOverviewCards => '개요 카드';

  @override
  String get plugslotsSurfaceFilesActions => '파일 작업';

  @override
  String get plugslotsSurfaceDiffActions => '변경 비교 작업';

  @override
  String get plugslotsSurfaceArtifactsActions => '결과물 작업';

  @override
  String get plugslotsSurfaceTerminalToolbar => '터미널 도구 모음';

  @override
  String get plugslotsSurfaceComposerCommands => '슬래시 명령어';

  @override
  String get plugslotsSurfaceComposerMentions => '@ 멘션 소스';

  @override
  String get plugslotsSurfaceMessageFences => '메시지 뷰 블록';

  @override
  String get plugslotsSurfaceComposerDocks => '입력창 도크';

  @override
  String get plugslotsSurfaceThemes => '테마';

  @override
  String get plugslotsSurfaceCanvases => '오프라인 캔버스';

  @override
  String plugslotsPluginSource(String plugin) {
    return '\'$plugin\' 제공';
  }

  @override
  String get plugslotsMoreSettings => '플러그인 설정 더 보기';

  @override
  String get plugslotsHeaderMore => '플러그인 작업 더 보기';

  @override
  String get plugslotsQuickPanelSection => '플러그인 바로가기';

  @override
  String get plugslotsDrawerShortcuts => '플러그인 바로가기';

  @override
  String get plugslotsTerminalToolbar => '플러그인 명령';

  @override
  String get plugslotsTerminalRunConfirmTitle => '터미널에서 명령을 실행할까요?';

  @override
  String plugslotsTerminalRunConfirmBody(String plugin, String cwd, String command) {
    return '\'$plugin\'에서 $cwd 경로로 다음을 실행하려고 합니다:\n$command';
  }

  @override
  String get plugslotsTerminalRunAction => '실행';

  @override
  String get plugslotsFilesActions => '플러그인 파일 작업';

  @override
  String get plugslotsDiffActions => '플러그인 diff 작업';

  @override
  String get plugslotsArtifactsActions => '플러그인 결과물 작업';

  @override
  String plugslotsWantsDiff(String plugin) {
    return '\'$plugin\'에서 이 diff를 읽으려고 합니다';
  }

  @override
  String plugslotsFenceExpand(String plugin) {
    return '\'$plugin\' 뷰 펼치기';
  }

  @override
  String get plugslotsFenceSource => '소스 보기';

  @override
  String get plugslotsFenceLoading => '플러그인 뷰 불러오는 중…';

  @override
  String get plugslotsDockPin => '도크 고정';

  @override
  String get plugslotsHeaderPin => '상단 버튼 고정';

  @override
  String get plugslotsDrawerPin => '사이드바 바로가기 고정';

  @override
  String plugslotsPinLimit(int max) {
    return '여기에는 최대 $max개까지 고정할 수 있어요';
  }

  @override
  String get plugslotsExternalAgentHint => '현재 호스트 브리지의 플러그인 사용 중';

  @override
  String plugslotsAttachFailed(String plugin) {
    return '\'$plugin\'의 파일을 첨부하지 못했습니다';
  }

  @override
  String plugslotsAttachLimit(int count) {
    return '한 번에 최대 $count개, 파일당 8 MiB까지 첨부할 수 있어요';
  }

  @override
  String get plugslotsPromptSubmit => '확인';

  @override
  String get plugslotsPromptCancel => '취소';

  @override
  String get plugslotsBeforeSendSwitch => '전송 전 메시지 확인';

  @override
  String get plugslotsBeforeSendSubtitle => '전송 전에 초안을 검토하거나 수정할 수 있도록 허용 (기본 꺼짐)';

  @override
  String plugslotsBeforeSendBlocked(String plugin, String warning) {
    return '\'$plugin\'에서 전송을 막았습니다: $warning';
  }

  @override
  String get plugslotsBeforeSendSendAnyway => '무시하고 전송';

  @override
  String plugslotsBeforeSendConfirmTitle(String plugin) {
    return '\'$plugin\'의 전송 전 확인';
  }

  @override
  String get plugslotsBeforeSendUseModified => '변경 내용으로 전송';

  @override
  String get plugslotsBeforeSendSendOriginal => '원문 전송';

  @override
  String plugslotsBeforeSendModifiedToast(String plugin) {
    return '\'$plugin\'에서 초안을 수정했어요. 확인 후 전송해 주세요';
  }

  @override
  String get plugslotsClearData => '플러그인 데이터 지우기';

  @override
  String get plugslotsClearDataDone => '플러그인 데이터를 지웠습니다';

  @override
  String get plugslotsThemesSection => '플러그인 테마';

  @override
  String get plugslotsThemesEmpty => '플러그인에서 제공하는 테마가 없습니다';

  @override
  String get plugslotsThemePreview => '미리보기';

  @override
  String get plugslotsThemeApply => '테마 적용';

  @override
  String get plugslotsThemeSafeModeFallback => '안전 모드에서는 플러그인 테마가 잠시 중단됩니다';

  @override
  String get plugslotsThemeUnavailableFallback => '플러그인 테마를 사용할 수 없어 기본 외관으로 복원했습니다';

  @override
  String get plugslotsCanvasLoading => '플러그인 캔버스 불러오는 중…';

  @override
  String get plugslotsCanvasUnavailable => '이 플랫폼에서는 플러그인 캔버스를 지원하지 않습니다';

  @override
  String get plugslotsCanvasFallbackAction => '네이티브 패널 열기';

  @override
  String get plugslotsCanvasCrashed => '플러그인 캔버스가 응답하지 않습니다';

  @override
  String plugslotsCanvasCircuitOpen(String plugin) {
    return '\'$plugin\' 캔버스에서 오류가 반복되어 잠시 중단했습니다';
  }

  @override
  String get plugslotsCanvasOffline => '지금은 플러그인 캔버스 리소스를 불러올 수 없습니다';

  @override
  String plugslotsCanvasOpenLinkTitle(String host) {
    return '외부 링크 $host을(를) 열까요?';
  }

  @override
  String get plugslotsCanvasRetry => '다시 불러오기';

  @override
  String get marketFlagBeforeSend => '전송 전 메시지 확인';

  @override
  String get marketFlagBeforeSendBody => '전송 전 훅을 선언하며, 사용자가 직접 허용한 경우 초안을 읽거나 수정할 수 있습니다';

  @override
  String get marketFlagCanvas => '오프라인 샌드박스 캔버스';

  @override
  String get marketFlagCanvasBody => '네트워크 접근 없이 포함된 로컬 정적 리소스만 사용하는 사용자 지정 캔버스 뷰입니다';

  @override
  String get marketFeatureNativeCanvas => '오프라인 캔버스';

  @override
  String get marketFeatureNativeTheme => '테마';

  @override
  String get marketFeatureNativeHooks => '이벤트 훅';

  @override
  String get nearbyThisChat => '이 채팅';

  @override
  String get nearbyPermissionTitle => '이 채팅의 권한';

  @override
  String nearbyNewChatDefault(String name) {
    return '새 채팅 기본값: $name';
  }

  @override
  String get nearbySetAsDefault => '새 채팅 기본값으로 설정';

  @override
  String get nearbyManageModels => '모델 관리';

  @override
  String nearbyPermissionPill(String name) {
    return '이 채팅의 권한: $name';
  }

  @override
  String get nearbyChange => '변경';

  @override
  String get performanceTitle => '성능';

  @override
  String get performanceAuto => '자동';

  @override
  String get performanceFull => '전체';

  @override
  String get performanceLight => '경량';

  @override
  String get performanceAutoHint => '기기에 맞춰 기본 효과를 조절해요';

  @override
  String get performanceFullHint => '블러와 애니메이션을 모두 유지해요';

  @override
  String get performanceLightHint => '상시 효과와 리소스 사용을 줄여요';

  @override
  String get performanceChoiceHint => '직접 선택한 펫과 엔진 설정이 우선 적용돼요';

  @override
  String get performanceCooling => '발열을 낮추기 위해 효과를 줄이고 있어요. 온도가 내려가면 복구돼요';

  @override
  String get performanceEffects => '인터페이스 효과';

  @override
  String get performanceBlur => '글래스 블러';

  @override
  String get performanceAnimations => '인터페이스 애니메이션';

  @override
  String get performanceSystemMotion => '시스템의 \'애니메이션 제거\' 설정도 함께 따라요';

  @override
  String get performanceFluid => '플루이드 모션';

  @override
  String get performanceFluidHint => '탄성 있는 움직임, 터치 글로우, 카드로 펼쳐지는 페이지 전환. 배터리 소모는 거의 없어요';

  @override
  String get performanceMotionDetails => '모션 세부 설정';

  @override
  String get performanceMotionDetailsHint => '점진적 블러, 빛 스캔, 텍스트 등장 효과를 원하는 대로 조절해요';

  @override
  String get performanceProgressiveBlur => '점진적 가장자리 블러';

  @override
  String get performanceProgressiveBlurHint => '상단 및 하단 바 아래로 콘텐츠가 부드럽게 흐려지며 전환돼요';

  @override
  String get performanceTextShimmer => '추론 텍스트 빛 스캔';

  @override
  String get performanceTextShimmerHint => '추론 및 실행 상태 텍스트에 은은한 빛 흐름 효과를 줘요';

  @override
  String get performanceTextScramble => '텍스트 스크램블 등장';

  @override
  String get performanceTextScrambleHint => '제목과 상태가 바뀔 때 문자가 가볍게 디코딩되듯 전환돼요';

  @override
  String get performanceDynamicToolbar => '팝업 툴바 모션';

  @override
  String get performanceDynamicToolbarHint => '툴바가 펼쳐지고 접힐 때 스프링 전환을 사용해요';

  @override
  String get performanceFollowMode => '성능 모드에 따라 효과 자동 조절';

  @override
  String get performanceRemoteHint => '컴퓨터나 서버에 연결하면 이 기기의 부담을 줄일 수 있어요';

  @override
  String get performanceRefresh => '화면 주사율';

  @override
  String get performanceRefreshMax => '최대';

  @override
  String get performanceRefreshSystem => '시스템';

  @override
  String get performanceRefreshHint => '자동: 화면이 움직일 때 최대 주사율을 쓰고 멈추면 시스템에 맡겨요. 시스템: 전적으로 시스템이 결정해요.';

  @override
  String get performanceRefreshHintOhos =>
      '자동: 애니메이션과 스크롤 시 최대 주사율을 쓰고 멈추면 시스템에 맡겨요. 최대: 항상 최대 주사율을 유지하며 배터리 소모와 발열이 늘어요. 시스템: 별도로 요청하지 않아요.';

  @override
  String get performanceFrameCache => '프레임 캐시';

  @override
  String get performanceFrameCacheHint => '화면은 더 부드럽지만 터치 반응이 살짝 느려질 수 있어요';

  @override
  String get searchKwRefreshRate => '주사율 고주사율 120Hz 90Hz 부드러움 refresh rate';

  @override
  String get petActionSending => '전송 중…';

  @override
  String get petActionTargetChanged => '호스트가 변경되었어요. \'빠른 질문\'을 다시 열어 주세요. 입력한 내용은 유지돼요.';

  @override
  String get petActionSendFailed => '전송하지 못했어요. 입력한 내용은 유지되니 다시 시도해 주세요.';

  @override
  String get petActionBusy => '이 채팅은 지금 응답 중이에요. \'새 채팅\'을 선택해 주세요.';

  @override
  String get petActionVoiceMissing => '먼저 앱에서 오프라인 음성 모델을 다운로드해 주세요.';

  @override
  String get petActionVoiceTitle => '음성으로 빠른 질문';

  @override
  String get petActionVoiceReturn => '펫으로 돌아가기';

  @override
  String get petActionVoiceStop => '녹음 종료';

  @override
  String get petActionVoiceStart => '녹음 시작';

  @override
  String get phoneDiagnosticsCollecting => '수집하는 중…';

  @override
  String get phoneDiagnosticsPacking => '압축하는 중…';

  @override
  String get phoneDiagnosticsSharing => '공유 화면 여는 중…';

  @override
  String get phoneDiagnosticsSaving => '\'다운로드\'에 저장하는 중…';

  @override
  String get phoneDiagnosticsShare => '진단 패키지 공유';

  @override
  String get phoneDiagnosticsShareHint => '문제 제보에 첨부';

  @override
  String get phoneDiagnosticsSave => '\'다운로드\'에 저장';

  @override
  String get phoneDiagnosticsSaveHint => '다운로드/DSH-Go에 저장';

  @override
  String get phoneDiagnosticsNote => '버전, 기기 정보, 로그 및 최근 충돌 기록이 포함되며 API 키와 토큰은 제외돼요';

  @override
  String get phoneDiagnosticsExport => '진단 패키지 내보내기';

  @override
  String get phoneSafeMode => '안전 모드';

  @override
  String get phoneEngineStartingSafeEllipsis => '안전 모드로 시작하는 중…';

  @override
  String get phoneEngineStartingEllipsis => '시작하는 중…';

  @override
  String get phoneEngineTidyingFilesEllipsis => '플러그인 파일 정리하는 중…';

  @override
  String get phoneEngineStoppingEllipsis => '중지하는 중…';

  @override
  String get phoneEngineStoppedNextSafe => '중지됨 · 다음에는 안전 모드로 시작';

  @override
  String get phoneEngineInstallingRuntime => '런타임 설치하는 중…';

  @override
  String get phoneEngineRuntimeNotInstalled => '런타임이 설치되지 않음';

  @override
  String get phoneEngineErrorSeeLogs => '엔진에 오류가 발생했어요. 로그에서 자세한 내용을 확인해 주세요.';

  @override
  String get phoneEngineTitle => '로컬 엔진';

  @override
  String get phoneEngineLocal => '로컬 엔진';

  @override
  String get phoneEngineLogs => '로그';

  @override
  String get phoneEngineAutoStart => '앱을 열 때 자동 시작';

  @override
  String get phoneEngineKeepAlive => '백그라운드 실행';

  @override
  String get phoneEngineKeepAliveHint => '시스템이 엔진을 종료하지 않도록 유지해요';

  @override
  String get phoneEngineDiagnostics => '진단';

  @override
  String get phoneEngineDiagnosticsHint => '실행 정보 및 문제 제보';

  @override
  String get phoneEngineRuntime => '런타임';

  @override
  String get phoneEngineArchitecture => '아키텍처';

  @override
  String get phoneEngineStopTitle => '엔진을 중지할까요?';

  @override
  String get phoneEngineStopBody => '진행 중인 대화가 중단돼요. 언제든 다시 시작할 수 있어요.';

  @override
  String get phoneEngineInstallRuntime => '런타임 설치';

  @override
  String get phoneEngineStartAgain => '다시 시작';

  @override
  String get phoneEngineStart => '시작';

  @override
  String get phoneEngineRestart => '재시작';

  @override
  String get phoneEngineResetFailed => '초기화하지 못했어요';

  @override
  String get phoneEngineReset => '런타임 초기화';

  @override
  String get phoneEngineResetHint => '대화와 파일을 삭제한 뒤 다시 압축을 풀어요';

  @override
  String get phoneEngineResetTitle => '런타임을 초기화할까요?';

  @override
  String get phoneResetAlsoDeletes =>
      '/root 디렉터리에서 유지하도록 선택하지 않은 항목도 함께 삭제돼요. 워크스페이스 파일, AGENTS.md, 플러그인 데이터(예: 메모리)가 포함돼요.';

  @override
  String get phoneEngineKeepUiSkills => '화면 설정 및 스킬 유지';

  @override
  String get phoneEngineKeepPluginsSettings => '설치된 플러그인 및 설정 유지';

  @override
  String get phoneEngineDeleteReset => '삭제 후 초기화';

  @override
  String get phoneEngineNotInstalled => '설치되지 않음';

  @override
  String get phoneEngineInstalling => '설치 중';

  @override
  String get phoneEngineStoppedSafe => '중지됨 · 안전 모드';

  @override
  String get phoneEngineStartingSafe => '안전 모드로 시작 중';

  @override
  String get phoneEngineStarting => '시작 중';

  @override
  String get phoneEngineTidyingFiles => '플러그인 파일 정리 중';

  @override
  String get phoneEngineRunningProbation => '실행 중 · 시범';

  @override
  String get phoneEngineStartupFailed => '시작 실패';

  @override
  String get phoneEngineCrashed => '충돌함';

  @override
  String get phoneEngineKilled => '시스템에 의해 종료됨';

  @override
  String get phoneEngineError => '오류 발생';

  @override
  String get phoneEngineRuntimeCorrupt => '앱에 포함된 런타임 패키지가 손상됐어요. 앱을 다시 설치해 주세요.';

  @override
  String get phoneEngineExited => '엔진이 예기치 않게 종료됐어요';

  @override
  String get phoneEngineRuntimeMissing => '런타임이 아직 설치되지 않았어요';

  @override
  String get phoneEngineSafeUnsupported => '이 버전의 런타임은 안전 모드를 지원하지 않아요. 앱을 업데이트해 주세요.';

  @override
  String get phoneEngineRuntimeIncomplete => '앱에 포함된 런타임 패키지가 불완전해요. 앱을 다시 설치해 주세요.';

  @override
  String get phoneLogEmpty => '아직 로그가 없어요';

  @override
  String get phoneLogShareTitle => 'DSH 엔진 로그';

  @override
  String get phoneLogCopyAll => '모두 복사';

  @override
  String get phoneBackgroundAllow => '허용하러 가기';

  @override
  String get phoneToolScreen => '화면 보기';

  @override
  String get phoneToolCollect => '스크롤 수집';

  @override
  String get phoneToolTap => '탭';

  @override
  String get phoneToolType => '입력';

  @override
  String get phoneToolScroll => '스와이프';

  @override
  String get phoneToolKey => '키 누르기';

  @override
  String get phoneToolTapCoordinates => '좌표 탭';

  @override
  String get phoneToolHandoff => '직접 조작으로 전환';

  @override
  String get phoneToolOpenApp => '앱 열기';

  @override
  String get phoneToolListApps => '앱 목록 보기';

  @override
  String get phoneToolIntent => '시스템 작업';

  @override
  String get phoneToolNotify => '알림 보내기';

  @override
  String get phoneToolClipboard => '클립보드';

  @override
  String get phoneToolAction => '작업';

  @override
  String get phoneDecisionContinued => '계속 진행함';

  @override
  String get phoneDecisionDone => '실행됨';

  @override
  String get phoneDecisionAllowed => '허용함';

  @override
  String get phoneDecisionPauseExpired => '일시정지 시간 초과';

  @override
  String get phoneDecisionBlocked => '차단됨';

  @override
  String get phoneDecisionTimeout => '시간 초과';

  @override
  String get phoneDecisionUnavailable => '사용 불가';

  @override
  String get phoneDecisionScreenChanged => '화면 변경됨';

  @override
  String get phoneDecisionFailed => '실패';

  @override
  String get phoneActionLogTitle => '작업 기록';

  @override
  String get phoneActionLogSubtitle => '수행한 작업만 기록하고 화면 내용은 저장하지 않아요';

  @override
  String get phoneActionLogRefresh => '새로고침';

  @override
  String get phoneActionLogEmpty => '아직 기록이 없어요';

  @override
  String get phoneActionLogEmptyHint => 'DSH가 휴대폰에서 수행한 모든 단계가 여기에 기록돼요';

  @override
  String get phoneAppRuleDeny => '접근 금지';

  @override
  String get phoneAppRuleConfirm => '매 단계 확인';

  @override
  String get phoneAppRuleNormal => '일반';

  @override
  String get phoneAppRuleDenyHint => '읽기도 탭도 하지 않아요. 은행·결제 앱의 기본값이에요.';

  @override
  String get phoneAppRuleConfirmHint => '화면 읽기는 가능하지만 탭이나 입력 전에 먼저 물어봐요.';

  @override
  String get phoneAppRuleNormalHint => '전송 같은 민감한 작업 전에만 먼저 물어봐요';

  @override
  String get phoneAppRulesTitle => '앱 규칙';

  @override
  String get phoneAppRulesSubtitle => '목록에 없는 앱은 일반 규칙이 적용되며 민감한 작업은 계속 먼저 물어봐요';

  @override
  String get phoneAppRulesUnavailable => '앱 규칙을 불러올 수 없어요';

  @override
  String get phoneTryLater => '잠시 후 다시 시도해 주세요';

  @override
  String get phoneAppRulesChanged => '일반 · 직접 변경함';

  @override
  String get phoneAppRulesAdd => '앱 추가';

  @override
  String get phoneAppRulesAddHint => '패키지 이름으로 추가';

  @override
  String get phoneSensitiveActionsNote => '비밀번호, 인증 코드, 결제, 시스템 설정은 직접 처리해요';

  @override
  String get phoneAppRulesSaveFailed => '저장하지 못했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get phoneAppRulesAcceptRisk => '위험을 이해했으며 계속 변경';

  @override
  String get phoneAppRulesPackage => '패키지 이름';

  @override
  String get phoneAppRulesPackageHint => '\'설정 → 앱 → 앱 정보\'에서 확인할 수 있어요';

  @override
  String get phoneAlwaysAllowTitle => '항상 허용';

  @override
  String get phoneAlwaysAllowOff => '꺼짐';

  @override
  String phoneAlwaysAllowCount(int count) {
    return '$count개 앱 허용됨';
  }

  @override
  String get phoneAlwaysAllowSwitchHint => '선택한 앱으로 내용을 보낼 때 묻지 않고 바로 전송해요';

  @override
  String get phoneAlwaysAllowWarning => '켜면 DSH가 확인 없이 이 앱들로 내용을 바로 보내며, 보낸 내용은 취소할 수 없어요.';

  @override
  String get phoneAlwaysAllowConfirm => '켜기 확인';

  @override
  String get phoneAlwaysAllowAdd => '앱 추가';

  @override
  String get phoneAlwaysAllowEmpty => '허용된 앱이 아직 없어요';

  @override
  String get phoneAlwaysAllowRemove => '제거';

  @override
  String get phoneAlwaysAllowSaveFailed => '저장에 실패했어요';

  @override
  String get phoneDndRequiresAndroid => 'Android 14 이상이 필요해요';

  @override
  String get phoneDndHiddenScreen => '보이지 않는 화면에서 작업해요';

  @override
  String get phoneNotReadyYet => '아직 준비되지 않았어요';

  @override
  String get phoneActionFailedLater => '완료하지 못했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get phoneDndDisabled => '방해 금지 모드가 꺼졌어요';

  @override
  String get phoneDndEnabled => '방해 금지 모드가 켜졌어요';

  @override
  String get phoneDndShizukuPermissionFailed => '권한이 없어요. Shizuku \'앱 관리\'에서 DSH Go를 허용해 주세요.';

  @override
  String get phoneDndPairedConnect => '페어링됐어요. \'연결\'을 탭하세요.';

  @override
  String get phoneDndTitle => '방해 금지 모드';

  @override
  String get phoneDndSubtitle => '보이지 않는 화면에서 작업해 휴대폰 사용을 방해하지 않아요';

  @override
  String get phoneDndUnsupported => '이 휴대폰에서는 사용할 수 없어요. Android 14 이상이 필요해요.';

  @override
  String get phoneDndRequirements => '사용 조건';

  @override
  String get phoneDndKeepUnlocked => '화면을 켜고 잠금 해제 상태로 유지하세요.';

  @override
  String get phoneDndReactivate => '휴대폰을 재부팅한 뒤 다시 활성화하세요.';

  @override
  String get phoneDndKeepDebugging => 'Shizuku 또는 직접 ADB를 사용할 때는 Wi-Fi에 연결하고 무선 디버깅을 켜 두세요.';

  @override
  String get phoneReady => '사용 준비됨';

  @override
  String get phoneDndDirectAdb => '직접 ADB';

  @override
  String get phoneDndChannels => '연결 방식';

  @override
  String get phoneDndShizukuFor => 'Shizuku 앱이 설치된 휴대폰';

  @override
  String get phoneDndSuiFor => 'Magisk 또는 KernelSU에 Sui 모듈 설치됨';

  @override
  String get phoneDndRootFor => 'root 권한이 있는 휴대폰';

  @override
  String get phoneDndAdbFor => '별도 앱 없이 무선 디버깅 사용';

  @override
  String get phoneDndStateInUse => '사용 중';

  @override
  String get phoneDndStateNotReady => '준비 안 됨';

  @override
  String get phoneDndStateUsable => '사용 가능';

  @override
  String get phoneDndStateNeedsGrant => '권한 필요';

  @override
  String get phoneDndStateNotRunning => '실행 안 됨';

  @override
  String get phoneDndStateNotInstalled => '미설치';

  @override
  String get phoneDndStateNotFound => '감지 안 됨';

  @override
  String get phoneDndStateViaSui => 'Sui 제공';

  @override
  String get phoneDndStateWaiting => '권한 대기 중';

  @override
  String get phoneDndStateDisconnected => '연결 안 됨';

  @override
  String get phoneDndStateNotPaired => '페어링 안 됨';

  @override
  String get phoneDndShizukuViaSui => '이 휴대폰의 Shizuku 인터페이스는 Sui가 제공하고 있어요. Sui를 사용해 주세요.';

  @override
  String get phoneDndSuiMissing => 'Sui가 감지되지 않았어요. Magisk 또는 KernelSU에서 Sui 모듈을 설치하고 재부팅한 뒤 다시 시도해 주세요.';

  @override
  String get phoneDndSuiRunning => 'Sui 인터페이스 사용 가능';

  @override
  String get phoneDndSuiStopped => 'Sui 인터페이스를 사용할 수 없어요. 모듈이 활성화되어 있는지 확인하고 재부팅한 뒤 다시 시도해 주세요.';

  @override
  String get phoneDndSuiAllSet => 'Sui가 실행 중이고 권한도 허용됐어요. 이제 백그라운드 화면을 연결하세요.';

  @override
  String get phoneDndSuiPermissionFailed => 'Sui 권한을 요청하지 못했어요. Sui 모듈이 활성화되어 있는지 확인하고 다시 시도해 주세요.';

  @override
  String get phoneDndRootWaiting => 'root 권한을 기다리고 있어요. root 관리자 팝업에서 선택해 주세요.';

  @override
  String get phoneDndRootConnected =>
      'root가 연결됐어요. 연결이 끊기면 여기서 다시 선택해야 해요. \'추가 설정\'에서 \'root 채널 유지\'를 켜면 끊어질 때 자동으로 다시 요청해요.';

  @override
  String get phoneDndRootConnectedKept => 'root가 연결됐어요. 연결이 끊기면 DSH Go가 자동으로 다시 요청해요.';

  @override
  String get phoneDndRootRetry => 'root 권한 다시 요청';

  @override
  String get phoneDndInstallShizuku => '먼저 Shizuku를 설치해 주세요 (무료, 오픈 소스).';

  @override
  String get phoneDndOpenShizukuSite => 'Shizuku 공식 사이트 열기';

  @override
  String get phoneDndStartShizuku => 'Shizuku를 열고 Wi-Fi에 연결된 상태에서 \'무선 디버깅으로 시작\'을 진행하세요. 돌아오면 자동으로 새로고침돼요.';

  @override
  String get phoneDndGrantShizukuHint => 'Shizuku가 실행 중이에요. 이제 DSH Go에 권한을 허용해 주세요.';

  @override
  String get phoneDndGrantShizuku => 'DSH Go 권한 허용';

  @override
  String get phoneDndShizukuAllSet => 'Shizuku가 실행 중이고 권한도 허용됐어요. 이제 백그라운드 화면을 연결하세요.';

  @override
  String get phoneDndShizukuInstalled => 'Shizuku 설치됨';

  @override
  String get phoneDndShizukuRunning => 'Shizuku 실행 중';

  @override
  String get phoneDndShizukuGranted => 'DSH Go 권한 허용됨';

  @override
  String get phoneDndShizukuCompatibility => '이 Android 버전은 공식 Shizuku 버전과 호환성 문제가 있어요.';

  @override
  String get phoneDndWirelessDebuggingOn => '무선 디버깅 켜짐';

  @override
  String get phoneDndPaired => '페어링됨';

  @override
  String get phoneDndConnected => '연결됨';

  @override
  String get phoneDndDeveloperOptionsStep =>
      '개발자 옵션 켜기: \'휴대전화 정보\'에서 \'빌드 번호\'를 7번 연속 탭하세요.\n\n샤오미는 \'내 기기 → 전체 사양 및 정보\'에서 \'OS 버전\', vivo는 \'소프트웨어 버전\'을 탭하세요.';

  @override
  String get phoneDndWirelessDebuggingStep => 'Wi-Fi에 연결한 뒤 개발자 옵션(보통 \'시스템\' 또는 \'추가 설정\' 안)에서 \'무선 디버깅\'을 켜세요.';

  @override
  String get phoneDndStartPairingStep => '여기로 돌아와 \'페어링 시작\'을 탭하면 DSH가 알림을 보내요.';

  @override
  String get phoneDndGetPairingCodeStep => '\'무선 디버깅\'에서 \'페어링 코드로 기기 페어링\'을 탭하고 6자리 페어링 코드를 확인하세요.';

  @override
  String get phoneDndEnterPairingCodeStep => '알림창을 내려 DSH 알림에 페어링 코드를 입력한 뒤, 페어링이 완료되면 \'연결\'을 탭하세요.';

  @override
  String get phoneDndStartPairing => '페어링 시작';

  @override
  String get phoneDndPairingNotificationSent => '알림을 보냈어요. \'무선 디버깅\'에서 페어링 코드를 확인하세요.';

  @override
  String get phoneDndManualEntry => '직접 입력';

  @override
  String get phoneDndConnect => '연결';

  @override
  String get phoneDndManualEntryHint => '알림에 입력란이 없으면 \'직접 입력\'을 사용하세요';

  @override
  String get phoneDndXiaomiUsbHint => '\'USB 디버깅(보안 설정)\'을 켜려면 SIM 카드가 삽입되어 있고 샤오미 계정에 로그인되어 있어야 해요.';

  @override
  String get phoneDndEnterCodeTitle => '페어링 코드 입력';

  @override
  String get phoneDndCodeLabel => '6자리 페어링 코드';

  @override
  String get phoneDndPortLabel => '포트 (선택 사항)';

  @override
  String get phoneDndPortHint => '페어링 코드 아래 \'IP 주소 및 포트\'에서 콜론(:) 뒤의 숫자';

  @override
  String get phoneDndPair => '페어링';

  @override
  String get phoneConfirmAsk => '매번 묻기';

  @override
  String get phoneConfirmTask => '이번 작업만 생략';

  @override
  String get phoneConfirmAlways => '항상 생략';

  @override
  String get phoneConfirmAskHint => '새 앱 진입, 전송, 삭제, 결제 전에 먼저 물어봐요';

  @override
  String get phoneConfirmTaskHint => '이번 작업에서는 한 번만 물어봐요';

  @override
  String get phoneConfirmAlwaysHint => '묻지 않고 바로 작업해요';

  @override
  String get phoneConfirmTitle => '확인 방식';

  @override
  String get phoneConfirmAlwaysTitle => '확인을 항상 생략할까요?';

  @override
  String get phoneConfirmAlwaysBody => '앱 열기, 탭, 전송, 삭제가 묻지 않고 바로 실행돼요.';

  @override
  String get phoneConfirmSaveFailed => '변경하지 못했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get phoneEnableFailed => '켜지 못했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get phoneDisableFailed => '끄지 못했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get phoneEnabled => '켜짐';

  @override
  String get phoneDisabled => '꺼짐';

  @override
  String get phoneOpenAccessibilityFailed => '시스템 설정을 열 수 없어요. \'설정 → 접근성\'에서 DSH를 찾아 주세요.';

  @override
  String get phoneOpenAppInfoFailed => '앱 정보를 열 수 없어요. \'설정 → 앱\'에서 DSH Go를 찾아 주세요.';

  @override
  String get phoneStopFailed => '중지하지 못했어요. 플로팅 바나 알림의 \'중지\'를 탭해 주세요.';

  @override
  String get phoneControlTitle => '휴대폰 제어';

  @override
  String get phoneControlSubtitle => '화면을 보고 대신 탭해요. 언제든 멈출 수 있어요.';

  @override
  String get phoneControlWorking => '휴대폰을 제어하는 중';

  @override
  String get phoneControlTaskNoConfirmHint => '이번 작업은 확인 생략 · 플로팅 바에서 일시정지하거나 중지할 수 있어요';

  @override
  String get phoneControlFloatingBarHint => '플로팅 바에서도 일시정지하거나 중지할 수 있어요';

  @override
  String get phoneControlAdvanced => '추가 설정';

  @override
  String get phoneDndMoreChannels => '더 많은 연결 방식 (Root / Sui)';

  @override
  String get phoneDndChangeChannel => '연결 방식 변경';

  @override
  String get phoneDndPairingHelp => '페어링 도움말 / 직접 입력';

  @override
  String get phoneDndConnectHelp => '연결되지 않나요?';

  @override
  String get phoneDndPairNext => '먼저 개발자 옵션에서 \'무선 디버깅\'을 켠 뒤 \'페어링 시작\'을 탭하고 알림에 페어링 코드를 입력하세요.';

  @override
  String get phoneControlKeepAliveHint => '시스템이 접근성을 끄지 않도록 유지해요';

  @override
  String get phoneControlReadingEllipsis => '읽는 중…';

  @override
  String get phoneControlNotReady => '준비 안 됨';

  @override
  String get phoneControlNotEnabled => '꺼짐';

  @override
  String get phoneControlSafeModeNotLoaded => '안전 모드에서는 로드되지 않아요';

  @override
  String get phoneControlLocalOnly => '로컬 엔진에서만 사용할 수 있어요';

  @override
  String get phoneControlAfterEngineStarts => '엔진이 시작되면 적용돼요';

  @override
  String get phoneControlNeedsAccessibility => '마지막 한 단계: 접근성 켜기';

  @override
  String get phoneControlReady => '휴대폰을 제어할 수 있어요';

  @override
  String get phoneControlSetup => '준비';

  @override
  String get phoneControlAccessibilityService => '접근성 서비스';

  @override
  String get phoneControlAccessibilityReady => '화면을 보고 대신 탭할 준비가 됐어요';

  @override
  String get phoneControlAccessibilityReconnect => '서비스 연결이 끊겼어요. 껐다가 다시 켜 주세요.';

  @override
  String get phoneControlAccessibilityHint => '화면 읽기와 탭에 필요해요';

  @override
  String get phoneControlGoSettings => '설정으로 이동';

  @override
  String get phoneControlGoEnable => '켜러 가기';

  @override
  String get phoneControlAccessibilityBlocked => '접근성 스위치가 눌리지 않나요?';

  @override
  String get phoneControlRestrictedAfterAttempt => '켜지지 않은 것 같아요. 외부에서 설치한 앱은 먼저 \'제한된 설정 허용\'이 필요해요.';

  @override
  String get phoneControlRestrictedHint => '외부에서 설치한 앱은 먼저 \'제한된 설정 허용\'이 필요해요';

  @override
  String get phoneControlNotifications => '알림';

  @override
  String get phoneControlNotificationsPairingHint => '확인, 중지 및 페어링 코드에 알림이 필요해요';

  @override
  String get phoneControlNotificationsHint => '확인과 \'중지\' 버튼에 필요해요';

  @override
  String get phoneControlAllowed => '허용됨';

  @override
  String get phoneControlTry => '시험해 보기';

  @override
  String get phoneControlReadScreen => '현재 화면 읽기';

  @override
  String get phoneControlReadScreenHint => 'DSH가 무엇을 읽는지 확인해요. 모델에는 전송되지 않아요.';

  @override
  String get phoneControlEnableAccessibilityFirst => '먼저 접근성 서비스를 켜 주세요';

  @override
  String get phoneControlLoading => '불러오는 중';

  @override
  String get phoneControlRules => '규칙';

  @override
  String get phoneControlRecentActions => '최근 작업';

  @override
  String get phoneControlRecentActionsHint => '화면 내용을 제외하고 모든 단계가 기록돼요';

  @override
  String get phoneControlAllActions => '전체 기록';

  @override
  String get phoneControlModuleNotReady => '이 버전에서는 휴대폰 제어 모듈이 아직 준비되지 않았어요';

  @override
  String get phoneControlSafeModeUnavailable => '안전 모드에서는 사용할 수 없어요';

  @override
  String get phoneControlSafeModeHint => '안전 모드에서는 플러그인을 로드하지 않아요. 일반 모드로 돌아오면 사용할 수 있어요.';

  @override
  String get phoneControlRemoteHost => '현재 원격 호스트에 연결되어 있어요';

  @override
  String get phoneControlCapabilities => '켜면 할 수 있는 일';

  @override
  String get phoneControlIntents => '알람 설정, 일정 추가, 길 안내, 공유';

  @override
  String get phoneControlNoExtraPermissions => '추가 권한 필요 없음';

  @override
  String get phoneControlReadToTable => '화면을 읽어 표나 할 일로 정리';

  @override
  String get phoneControlNeedsAccessibilityHint => '접근성 켜기 필요';

  @override
  String get phoneControlTapType => '대신 탭하고 입력하기';

  @override
  String get phoneControlSensitiveHint => '전송이나 주문 전에 먼저 물어보며 결제는 직접 진행해요';

  @override
  String get phoneDisclosureWhatTitle => '무엇을 읽나요';

  @override
  String get phoneDisclosureWhatBody => '현재 화면의 텍스트를 읽어요. 비전 모델을 사용하는 경우 스크린샷이 포함될 수 있어요.';

  @override
  String get phoneDisclosureWhenTitle => '언제 읽나요';

  @override
  String get phoneDisclosureWhenBody => '작업을 요청하거나 \'현재 화면 읽기\'를 탭할 때만 읽으며 평소에는 읽지 않아요.';

  @override
  String get phoneDisclosureWhoTitle => '어디로 전송되나요';

  @override
  String get phoneDisclosureWhoBody => '선택한 클라우드 DeepSeek 모델로 전송돼요. 은행 카드 번호와 신분증 번호는 먼저 마스킹 처리돼요.';

  @override
  String get phoneDisclosureNeverTitle => '기본적으로 하지 않는 일';

  @override
  String get phoneDisclosureNeverBody =>
      '비밀번호나 인증 코드를 입력하지 않고, 시스템 설정을 바꾸지 않으며(해당 화면에서는 직접 조작하도록 넘겨줘요), 은행·결제 앱에도 접근하지 않아요.';

  @override
  String get phoneDisclosureStopTitle => '언제든 멈출 수 있어요';

  @override
  String get phoneDisclosureStopBody => '플로팅 바에서 언제든 일시정지, 중지하거나 방향을 바꿀 수 있어요. 작업 중에는 화면을 켜고 잠금 해제 상태를 유지해 주세요.';

  @override
  String get phoneDisclosureTitle => '휴대폰 제어를 켜기 전에';

  @override
  String get phoneDisclosureIntro => '켜면 DSH가 화면을 보고 대신 탭하며 작업을 처리해요. 먼저 아래 내용을 확인해 주세요:';

  @override
  String get phoneDisclosureRestartNote => '켜면 엔진이 한 번 재시작되며 진행 중인 응답이 중단돼요';

  @override
  String get phoneDisclosureNotNow => '나중에';

  @override
  String get phoneDisclosureAgreeEnable => '동의하고 켜기';

  @override
  String get phoneCheckUnknown => '잘 모르겠어요';

  @override
  String get phoneCheckYes => '예';

  @override
  String get phoneCheckNotYet => '아직 안 함';

  @override
  String get phoneRomStock => '순정 / 기타';

  @override
  String get phoneRestrictedAccessibility => '접근성';

  @override
  String get phoneRestrictedOpenAccessibility => '접근성 켜러 가기';

  @override
  String get phoneRestrictedOverlay => '플로팅 창';

  @override
  String get phoneRestrictedOpenOverlay => '플로팅 창 켜러 가기';

  @override
  String get phoneRestrictedTryAccessibility =>
      '먼저 \'접근성\'에서 DSH 스위치를 한 번 탭하고, \'제한된 설정\' 팝업이 뜨면 \'확인\'을 누르세요. 이 단계를 거쳐야 아래 옵션이 나타나요.';

  @override
  String get phoneRestrictedOpenInfoStep => '여기로 돌아와 \'앱 정보 열기\'를 탭하세요.';

  @override
  String get phoneRestrictedBackAccessibility => '\'접근성\'으로 돌아가 DSH를 켜세요.';

  @override
  String get phoneRestrictedMenuStep => '오른쪽 상단의 점 세 개를 탭하고 \'제한된 설정 허용\'을 선택한 뒤 화면 잠금을 인증하세요.';

  @override
  String get phoneRestrictedTryOverlay =>
      '먼저 \'플로팅 창\'에서 DSH Go 스위치를 한 번 탭하고, \'제한된 설정\' 팝업이 뜨면 \'확인\'을 누르세요. 이 단계를 거쳐야 아래 옵션이 나타나요.';

  @override
  String get phoneRestrictedBackOverlay => '\'플로팅 창\' 설정으로 돌아가 DSH Go를 켜세요.';

  @override
  String get phoneRestrictedHuaweiOverlay => '화웨이 HarmonyOS 4 이하 버전은 보통 이 단계가 필요 없어요. 바로 \'플로팅 창\'에서 DSH Go를 켜면 돼요.';

  @override
  String get phoneRestrictedHuaweiAccessibility => '화웨이 HarmonyOS 4 이하 버전은 보통 이 단계가 필요 없어요. 바로 \'접근성\'에서 DSH를 켜면 돼요.';

  @override
  String get phoneRestrictedVivoNote => 'OriginOS 버전에 따라 위치가 다를 수 있어요. 오른쪽 상단에 점 세 개가 없으면 앱 정보 페이지 맨 아래로 스크롤해 찾아보세요.';

  @override
  String get phoneRestrictedAdvancedStep => '\'고급 설정\'에서 \'제한된 설정 허용\'을 찾아 켜세요.';

  @override
  String get phoneRestrictedOppoNote =>
      'ColorOS에서 이 옵션이 보이지 않으면 기본 \'파일 관리\' 앱으로 DSH 설치 파일(APK)을 덮어씌워 다시 설치한 뒤(삭제할 필요 없이 데이터 유지) 접근성을 켜 주세요.';

  @override
  String get phoneRestrictedHuaweiNote => '접근성에서 \'제한된 설정\' 안내가 나타나면 \'순정 / 기타\' 단계를 따라 진행하세요.';

  @override
  String get phoneRestrictedTitle => '제한된 설정 허용';

  @override
  String get phoneRestrictedSteps => '단계';

  @override
  String get phoneRestrictedDiagram => '예시 그림';

  @override
  String get phoneRestrictedOpenInfo => '앱 정보 열기';

  @override
  String get phoneRestrictedOpenOverlayFailed => '플로팅 창 설정을 열 수 없어요. \'설정\'에서 \'플로팅 창\' 또는 \'다른 앱 위에 표시\'를 검색해 주세요.';

  @override
  String get phoneRestrictedOpenAccessibilityFailed => '접근성 설정을 열 수 없어요. \'설정\'에서 \'접근성\'을 검색해 주세요.';

  @override
  String get phoneRestrictedFootnote =>
      '기기마다 이름이 다를 수 있어요. 찾지 못하면 설정에서 \'제한된\'으로 검색하고, 그래도 안 되면 휴대폰을 재부팅한 뒤 다시 시도해 주세요.';

  @override
  String get phoneRestrictedAppInfo => '앱 정보';

  @override
  String get phoneRestrictedPermissionsManager => '권한 관리';

  @override
  String get phoneRestrictedBatterySaver => '절전 모드';

  @override
  String get phoneRestrictedAdvanced => '고급 설정';

  @override
  String get phoneRestrictedPermissions => '권한';

  @override
  String get phoneRestrictedBattery => '배터리';

  @override
  String get phoneRestrictedDiagramAdvanced => '예시: 앱 정보 페이지에서 \'고급 설정\'을 탭한 뒤 \'제한된 설정 허용\'을 켜세요';

  @override
  String get phoneRestrictedDiagramMenu => '예시: 앱 정보 페이지에서 오른쪽 상단의 점 세 개를 탭한 뒤 \'제한된 설정 허용\'을 선택하세요';

  @override
  String get phoneRestrictedCaptionAdvanced => '① \'고급 설정\' 탭';

  @override
  String get phoneRestrictedCaptionMenu => '① 오른쪽 상단 점 세 개 탭';

  @override
  String get phoneRestrictedCaptionToggle => '② 이 스위치 켜기';

  @override
  String get phoneRestrictedCaptionOption => '② 이 항목 선택';

  @override
  String get phoneScreenReadFailed => '화면을 읽지 못했어요';

  @override
  String get phoneScreenUnknownReason => '알 수 없는 이유';

  @override
  String get phoneScreenReadFailedHint => '접근성이 켜져 있는지 확인해 주세요. 비밀번호나 결제 화면은 시스템에서 읽기를 차단해요.';

  @override
  String get phoneScreenCurrent => '현재 화면';

  @override
  String get phoneScreenEmpty => '(화면에 읽을 수 있는 텍스트가 없어요)';

  @override
  String get phoneScreenReadNote => '모델이 보게 되는 텍스트예요. 이번 읽기는 모델로 전송되지 않았어요.';

  @override
  String get phoneFailureSafeStartup => '안전 모드에서도 시작하지 못했어요';

  @override
  String get phoneFailureSafeStartupHint => '전역 설정이나 런타임 문제일 가능성이 높아요';

  @override
  String get phoneFailureKilled => '시스템이 엔진을 종료했어요';

  @override
  String get phoneFailureKilledHint => '메모리 부족이나 시스템 절전 제한 때문일 가능성이 높아요';

  @override
  String get phoneFailureLaunch => '로컬 런타임을 시작하지 못했어요';

  @override
  String get phoneFailureLaunchHint => '로그에서 원인을 확인하거나 원격 호스트에 연결해 계속 사용하세요';

  @override
  String get phoneFailureTawcHint => 'PRoot로 로컬 엔진을 시작하지 못했어요. tawcroot로 실행해 볼 수 있으며 기존 런타임과 데이터는 그대로 유지돼요.';

  @override
  String get phoneFailureRetryWithTawcroot => 'tawcroot로 시작';

  @override
  String get phoneFailureNoSpaceHint => '저장 공간을 조금 확보한 뒤 다시 시도해 주세요';

  @override
  String get phoneFailureStartup => 'DSH를 시작하지 못했어요';

  @override
  String get phoneFailureCrashedEarly => 'DSH가 시작 직후 충돌했어요';

  @override
  String get phoneFailureCrashedLate => 'DSH가 실행 중 충돌했어요';

  @override
  String get phoneFailureFatal => '엔진에서 치명적인 오류가 보고됐어요';

  @override
  String get phoneFailureRestore => '설정 복원';

  @override
  String get phoneFailureDisableThirdParty => '서드파티 플러그인 비활성화';

  @override
  String get phoneFailureEnterSafe => '안전 모드로 진입';

  @override
  String get phoneFailureStartNormal => '일반 모드로 시작';

  @override
  String get phoneFailureGlobalPatch => '전역 패치';

  @override
  String get phoneFailureEnvironment => '환경 변수';

  @override
  String get phoneSafeMoveAsideTitle => '먼저 이 파일들을 옮겨 둘까요?';

  @override
  String get phoneSafeMoveAsideIntro => '이 파일들은 모든 설정에 적용되어 안전 모드에도 영향을 줘요:';

  @override
  String get phoneSafeMoveAsideNote => '삭제하지 않고 이름만 바꿀 뿐이에요(.off-시간 접미사 추가). 문제를 고친 뒤 원래 이름으로 되돌릴 수 있어요.';

  @override
  String get phoneSafeStartDirectly => '바로 시작';

  @override
  String get phoneSafeMoveAsideStart => '옮기고 시작';

  @override
  String get phoneSafeNoRestoreNeeded => '마지막 정상 작동 때와 설정이 같아 복원할 필요가 없어요';

  @override
  String get phoneSafeNoRestoreRecord => '이전에 정상 작동했던 설정 기록이 아직 없어요';

  @override
  String get phoneSafeRestoreTitle => '마지막 정상 설정으로 복원할까요?';

  @override
  String get phoneSafeRestoreStart => '복원 후 시작';

  @override
  String get phoneSafeRestoredStarting => '마지막 정상 설정을 복원했어요. 시작하는 중…';

  @override
  String get phoneSafeRestoreFailed => '복원하지 못했어요';

  @override
  String get phoneSafeStopIncomplete => '엔진이 완전히 중지되었는지 확인하지 못해 설정을 바꾸지 않았어요. 로그를 확인하고 다시 시도해 주세요.';

  @override
  String get phoneSafeRestartIncomplete => '설정은 적용됐지만 엔진이 아직 중지되지 않아 재시작하지 않았어요. 완전히 멈춘 뒤 다시 시작해 주세요.';

  @override
  String get phoneSafeRestoreIntro => 'DSH가 마지막으로 정상 작동했던 설정으로 돌아가요:';

  @override
  String get phoneSafeRestoreSettings => '• 당시 버전으로 설정 복원 (현재 설정은 백업으로 별도 저장)';

  @override
  String get phoneSafeRestoreNote => '플러그인을 삭제하지 않고 인터넷 연결도 필요 없어요. 비활성화된 플러그인은 언제든 다시 켤 수 있어요.';

  @override
  String get phoneSafeDisableThirdPartyTitle => '서드파티 플러그인을 비활성화하고 일반 모드로 재시작할까요?';

  @override
  String get phoneSafeDisableThirdPartyStart => '비활성화 후 재시작';

  @override
  String get phoneSafeDisableThirdPartyNone => '현재 활성화된 서드파티 플러그인이 없어요';

  @override
  String get phoneSafeDisableThirdPartyIntro => '활성 목록에서 아래 서드파티 플러그인을 제외한 뒤 일반 모드로 재시작해요:';

  @override
  String get phoneSafeDisableThirdPartyNote => '플러그인을 삭제하지 않으며 대화와 설정도 그대로 유지돼요. 플러그인 관리에서 언제든 다시 켤 수 있어요.';

  @override
  String get phoneSafeDisableThirdPartyStarting => '서드파티 플러그인을 비활성화했어요. 일반 모드로 시작하는 중…';

  @override
  String get phoneSafeDisableThirdPartyReopening => '서드파티 플러그인을 비활성화했어요. 적용을 위해 앱을 다시 여는 중…';

  @override
  String get phoneSafeDisableThirdPartyFailed => '서드파티 플러그인을 비활성화하지 못했어요';

  @override
  String get phoneSafeDisableThirdPartySettings => '서드파티 플러그인 비활성화 후 재시작';

  @override
  String get phoneSafeLeaveTitle => '일반 모드로 돌아갈까요?';

  @override
  String get phoneSafeLeaveBody => '원래 설정과 플러그인으로 시작해요. 안전 모드 중에 바꾼 웹 버전 설정은 유지되지 않아요.';

  @override
  String get phoneSafeLeave => '일반 모드로 복귀';

  @override
  String get phoneSafeMovePatch => '패치 옮겨 두기';

  @override
  String get phoneSafeMoveFiles => '파일 옮겨 두기';

  @override
  String get phoneSafeFailureLog => '실패 전후 로그';

  @override
  String get phoneSafeFailureLogEmpty => '실패 시점에 기록된 출력이 없어요';

  @override
  String get phoneSafeBannerTitle => '안전 모드 · 플러그인 로드 안 됨';

  @override
  String get phoneSafeBannerProbation => '일반 모드 시범 실행 중';

  @override
  String get phoneSafeBannerProbationHint => '2분 동안 오류가 없으면 복구가 완료돼요. 오류가 생기면 자동으로 안전 모드로 돌아가요.';

  @override
  String get phoneSafeBannerRunningHint => '대화는 안전하게 보관되어 있어요. 설정을 고친 뒤 일반 모드로 돌아가세요.';

  @override
  String get phoneSafeBannerFailedHint => '안전 모드에서도 시작하지 못했어요. 엔진 페이지에서 확인해 주세요.';

  @override
  String get phoneSafeBannerStoppedHint => '엔진이 중지됐어요. 다음에 시작할 때도 안전 모드로 실행돼요.';

  @override
  String get phoneSafeRepair => '복구 돕기';

  @override
  String get phoneSafeReasonStartup => '두 번 연속 시작 실패';

  @override
  String get phoneSafeReasonProbation => '일반 모드 복귀 후 다시 충돌함';

  @override
  String get phoneSafeReasonManual => '수동으로 켬';

  @override
  String get phoneSafeNormalSettingsHint => '원래 설정과 플러그인으로 재시작';

  @override
  String get phoneSafeStartSettings => '안전 모드로 시작';

  @override
  String get phoneSafeStartSettingsHint => '플러그인을 로드하지 않고 시작 문제 점검';

  @override
  String get phoneSafeAutoSettings => '자동 안전 모드';

  @override
  String get phoneSafeAutoSettingsHint => '시작이 연속 실패하면 자동으로 전환';

  @override
  String get phoneAccentMist => '미스트';

  @override
  String get phoneAccentDaiqing => '청록';

  @override
  String get phoneAccentDusk => '더스크';

  @override
  String get phoneAccentTurquoise => '터쿼이즈';

  @override
  String get phoneAccentAmber => '앰버';

  @override
  String get phoneAccentGraphite => '그래파이트';

  @override
  String get phoneAccentCustom => '사용자 지정';

  @override
  String phoneEngineInstallPercent(int percent) {
    return '설치 중 · $percent%';
  }

  @override
  String phoneEngineStatusSemantics(String prefix, String status) {
    return '$prefix 엔진: $status';
  }

  @override
  String phoneLogLineCount(int count) {
    return '$count줄';
  }

  @override
  String phoneSafeDisableThirdPartySettingsHint(int count) {
    return '활성화된 서드파티 플러그인 $count개를 비활성화하고 일반 모드로 재시작해요. 삭제되거나 대화가 지워지지 않아요.';
  }

  @override
  String phoneLogCopiedLines(int count) {
    return '$count줄 복사됨';
  }

  @override
  String phoneAppRuleDefault(String rule) {
    return '기본값: $rule';
  }

  @override
  String phoneAppRulesLoosenTitle(String app) {
    return 'DSH가 \'$app\' 앱을 조작하도록 허용할까요?';
  }

  @override
  String phoneAppRulesSkipStepsTitle(String app) {
    return '\'$app\' 앱에서 매 단계 확인을 끌까요?';
  }

  @override
  String phoneDndBrowserFailed(String url) {
    return '브라우저를 열 수 없어요. URL: $url';
  }

  @override
  String phoneDndChannelReady(String channel) {
    return '$channel · 사용 가능';
  }

  @override
  String phoneDndChannelStatus(String channel, String reason) {
    return '$channel · $reason';
  }

  @override
  String phoneDndUsing(String channel) {
    return '사용 중: $channel';
  }

  @override
  String phoneDndEnableWith(String mode) {
    String _temp0 = intl.Intl.selectLogic(mode, {
      'shizuku': 'Shizuku로 켜기',
      'sui': 'Sui로 켜기',
      'root': 'Root로 켜기',
      'adb': '직접 ADB로 켜기',
      'other': '방해 금지 모드 켜기',
    });
    return '$_temp0';
  }

  @override
  String phoneDndSwitchTo(String mode) {
    String _temp0 = intl.Intl.selectLogic(mode, {
      'shizuku': 'Shizuku로 전환',
      'sui': 'Sui로 전환',
      'root': 'Root로 전환',
      'adb': '직접 ADB로 전환',
      'other': '이 채널로 전환',
    });
    return '$_temp0';
  }

  @override
  String phoneControlWorkingApp(String app) {
    return '\'$app\' 제어 중';
  }

  @override
  String phoneControlPolicySummary(int denied, int confirmed) {
    return '접근 금지 $denied개 · 매 단계 확인 $confirmed개';
  }

  @override
  String phoneControlRemoteHint(String host) {
    return '\'$host\'의 DSH는 이 휴대폰을 제어할 수 없어요. \'이 휴대폰\'으로 전환하면 사용할 수 있어요.';
  }

  @override
  String phoneRestrictedSubtitle(String place) {
    return '외부에서 설치한 앱은 이 항목을 먼저 허용해야 $place 스위치를 켤 수 있어요';
  }

  @override
  String phoneRestrictedDone(String place) {
    return '$place 설정이 켜졌어요. 이제 돌아가셔도 돼요.';
  }

  @override
  String phoneFailurePlugins(String plugins) {
    return '\'$plugins\' 플러그인과 관련이 있을 수 있어요';
  }

  @override
  String phoneFailureRequired(String components) {
    return '필수 구성 요소($components)가 시작 검사를 통과하지 못했어요';
  }

  @override
  String phoneSafeRestoreAt(String when) {
    return 'DSH가 $when에 정상 작동하던 설정으로 복원해요:';
  }

  @override
  String phoneSafeRestoreDisable(String plugins) {
    return '• 비활성화: $plugins';
  }

  @override
  String phoneSafeRestoreChanged(String plugins) {
    return '  ($plugins 항목은 이후 업데이트되어 우선 비활성화만 가능해요)';
  }

  @override
  String phoneSafeRestoreEnable(String plugins) {
    return '• 다시 활성화: $plugins';
  }

  @override
  String phoneSafeTodayTime(String time) {
    return '오늘 $time';
  }

  @override
  String phoneSafeReasonPlugins(String plugins) {
    return '두 번 연속 시작 실패 · 의심 플러그인: $plugins';
  }

  @override
  String get phoneListSeparator => ', ';

  @override
  String get phonePluginQuoteSeparator => '\', \'';

  @override
  String phoneEngineRunningAt(String address) {
    return '실행 중 · $address';
  }

  @override
  String phoneEngineSafeAt(String address) {
    return '안전 모드 · $address';
  }

  @override
  String get phoneAppRulesLoosenBody =>
      '은행·결제 앱은 자동 조작을 감지해 로그인을 제한하거나 계정을 정지할 수 있어요. DSH는 기본적으로 비밀번호를 입력하거나 결제하지 않아요.';

  @override
  String get phoneAppRulesSkipStepsBody =>
      'WeChat 같은 앱은 자동화 감지 정책이 있어 강제 로그아웃될 수 있어요.\n\n\'일반\'으로 바꾸면 메시지 전송 같은 민감한 작업 전에만 먼저 물어봐요.';

  @override
  String get phoneResetDeletesChatsWorkspaces => '대화 및 워크스페이스';

  @override
  String get phoneResetBodyChatsWorkspaces => '대화와 워크스페이스를 삭제한 뒤 런타임을 다시 설치해요.';

  @override
  String get phoneResetDeletesWithPlugins => '대화, 워크스페이스, 플러그인 및 설정';

  @override
  String get phoneResetBodyWithPlugins => '대화, 워크스페이스, 플러그인과 설정을 삭제한 뒤 런타임을 다시 설치해요.';

  @override
  String get phoneResetDeletesWithUi => '대화, 워크스페이스, 화면 설정 및 스킬';

  @override
  String get phoneResetBodyWithUi => '대화, 워크스페이스, 화면 설정과 스킬을 삭제한 뒤 런타임을 다시 설치해요.';

  @override
  String get phoneResetDeletesEverything => '대화, 워크스페이스, 플러그인, 설정, 화면 설정 및 스킬';

  @override
  String get phoneResetBodyEverything => '대화, 워크스페이스, 플러그인, 설정, 화면 설정과 스킬을 삭제한 뒤 런타임을 다시 설치해요.';

  @override
  String phoneEngineStorageDetails(String needed, String free) {
    return '저장 공간이 부족해요. 약 $needed MB가 필요하지만 현재 $free MB만 사용할 수 있어요.';
  }

  @override
  String get phoneControlEnabledRestarting => '켜짐 · 엔진 재시작 중';

  @override
  String get phoneControlDisabledRestarting => '꺼짐 · 엔진 재시작 중';

  @override
  String get phoneControlEnabledPending => '켜짐 · 엔진이 시작되면 적용돼요';

  @override
  String get phoneReturnAfterDone => '완료 후 DSH Go로 돌아가기';

  @override
  String get phoneReturnAfterDoneHint => '플로팅 바를 접고 대화로 돌아가 결과를 봐요';

  @override
  String get phoneFloatingBar => '플로팅 바';

  @override
  String get phoneIdleOpacity => '대기 시 불투명도';

  @override
  String get phoneAutoCollapse => '대기 시 자동으로 접기';

  @override
  String get phoneAutoCollapseHint => '잠시 대기하면 작은 동그라미로 줄어들어요. 끄면 직접 탭할 때만 접혀요.';

  @override
  String get phoneEdgeGlow => '화면 테두리 빛 효과';

  @override
  String get phoneEdgeGlowHint => '제어하는 동안 화면 가장자리에 흐르는 빛을 표시해요';

  @override
  String get phoneSystemIsland => '시스템 아일랜드에 표시';

  @override
  String get phoneSystemIslandHint =>
      'Android 16 실시간 업데이트 또는 HyperOS 포커스 알림을 지원하는 기기(샤오미, OPPO/OnePlus/realme, Honor, Pixel, 삼성 등)에서 플로팅 바 대신 시스템 아일랜드나 상태 표시줄 캡슐을 사용해요';

  @override
  String get phoneSystemIslandOff => '먼저 알림 설정에서 \'실시간 알림\'을 켜 주세요. 꺼져 있으면 계속 플로팅 바가 표시돼요.';

  @override
  String get phoneSystemIslandUnsupported => '이 휴대폰에서는 사용할 수 있는 시스템 아일랜드가 없어 플로팅 바를 사용해요';

  @override
  String get phoneDeveloperOptions => '개발자 옵션';

  @override
  String get phoneDirectEngine => '로컬 엔진 직접 실행';

  @override
  String get phoneDirectHint =>
      '실험 기능이며 기본값은 꺼짐이에요. 다음 시작부터 적용돼요.\n\n일부 기기(예: Android 16)에서는 직접 실행이 차단될 수 있으며, 이 경우 자동으로 호환 실행으로 전환되고 데이터는 안전해요.';

  @override
  String get phoneDirectFailedHint => '직접 실행에 실패해 호환 실행으로 자동 전환됐어요. 엔진을 중지한 뒤 다시 켜서 시도할 수 있어요.';

  @override
  String get phoneDirectCompatibleHint => '이번에는 호환 실행으로 전환됐어요(위 이유 참고). 옵션은 유지되며 다음 시작 때 다시 시도해요.';

  @override
  String get phoneDirectStopFirst => '실행 방식을 바꾸기 전에 먼저 로컬 엔진을 중지해 주세요.';

  @override
  String get phoneDirectSafeHint => '안전 모드에서는 호환 실행을 사용해요. 일반 모드로 돌아오면 이 설정이 적용돼요.';

  @override
  String get phoneDirectNeedsRuntime => '이 옵션을 사용하려면 직접 실행을 지원하는 런타임이 필요해요.';

  @override
  String get phoneDirectChangeFailed => '실행 방식을 바꾸지 못했어요. 로컬 엔진을 중지한 뒤 다시 시도해 주세요.';

  @override
  String get phoneTawcEngine => 'tawcroot 고속 실행';

  @override
  String get phoneTawcHint =>
      '기본값은 켜짐이며 다음 시작부터 적용돼요(\'직접 실행\'과 동시 사용 불가). 시작 속도가 약 3배 빨라지고 패키지 설치와 apt도 빨라져요. 실패하면 호환 실행으로 자동 전환돼요.\n\n끈 뒤 첫 시작에서는 하드 링크를 일반 파일로 정리하므로 시간이 조금 더 걸릴 수 있어요.';

  @override
  String get phoneTawcFailedHint => 'tawcroot 시작에 실패해 호환 실행으로 전환됐어요. 엔진을 중지한 뒤 다시 켜서 시도할 수 있어요.';

  @override
  String get phoneTawcUnavailable => '현재 설치 패키지에 tawcroot가 포함되어 있지 않거나 Android 10 미만이에요';

  @override
  String get phoneLaunchTawcroot => 'tawcroot';

  @override
  String get phoneTawcLaunchFailed => 'tawcroot 시작 실패';

  @override
  String get phoneTawcUnsupported => '이번 시작 옵션은 tawcroot에서 아직 지원하지 않아 우선 호환 실행을 사용해요';

  @override
  String get phoneActualLaunchMode => '현재 실행 방식';

  @override
  String get phoneLaunchNotObserved => '실행 안 됨';

  @override
  String get phoneLastLaunchSelection => '마지막 실행 방식';

  @override
  String get phoneDirectRejectedReason => '호환 실행 전환 이유';

  @override
  String get phoneLaunchFailureReason => '마지막 시작 실패';

  @override
  String get phoneReturnCompatible => '호환 실행으로 전환';

  @override
  String get phoneLaunchDirect => '직접 실행';

  @override
  String get phoneLaunchCompatible => '호환 실행';

  @override
  String get phoneDirectIncompatibleFiles => '플러그인 파일 정리가 필요해 우선 호환 실행을 사용해요';

  @override
  String get phoneDirectNotEnoughSpace => '저장 공간이 부족해 우선 호환 실행을 사용해요';

  @override
  String get phoneDirectMigrationFailed => '파일 정리가 끝나지 않아 우선 호환 실행을 사용해요';

  @override
  String get phoneDirectLaunchFailed => '직접 실행 실패';

  @override
  String get phoneLaunchStartFailed => '시작을 완료하지 못했어요';

  @override
  String phoneLaunchExited(String code) {
    return '종료 코드 $code';
  }

  @override
  String get phoneDndManualConnect => '포트로 연결';

  @override
  String get phoneDndConnectPortLabel => '연결 포트';

  @override
  String get phoneDndConnectPortHint => '\'무선 디버깅\' 첫 화면의 \'IP 주소 및 포트\'에서 콜론(:) 뒤 숫자를 입력하세요(페어링 코드 팝업의 포트가 아니에요).';

  @override
  String get phonePreviewTitle => '백그라운드 화면 실시간 보기';

  @override
  String get phonePreviewDescription => '미리보기가 보일 때만 프레임을 가져오며 기기 내부에만 머물러요. 보기 전용이며 탭할 수 없어요.';

  @override
  String get phonePreviewOpen => '백그라운드 화면 보기';

  @override
  String phonePreviewTask(String taskId) {
    return '작업 $taskId 미리보기';
  }

  @override
  String get phonePreviewInUse => '다른 작업을 미리보는 중이에요';

  @override
  String get phonePreviewOff => '작업이 끝났거나 미리보기가 꺼졌어요';

  @override
  String get phonePreviewUnavailable => '화면을 미리볼 수 없거나 보호된 화면이에요';

  @override
  String get phonePreviewWaiting => '백그라운드 화면의 새 프레임을 기다리는 중이에요';

  @override
  String get phoneViewportTitle => '백그라운드 뷰포트';

  @override
  String get phoneViewportDescription => '다음에 새 백그라운드 화면을 만들 때 적용돼요(현재 화면은 유지되며, 직접 조작 후 재생성 시 적용). 앱 회전을 강제하지는 않아요.';

  @override
  String get phoneViewportPortrait => '세로';

  @override
  String get phoneViewportLandscape => '가로';

  @override
  String get phoneResumeTask => '휴대폰 제어 다시 허용';

  @override
  String get phoneResumeTaskHint => '이 대화의 이후 휴대폰 작업을 허용해요. 이미 완료된 작업은 다시 실행하지 않아요.';

  @override
  String get phoneResumeTaskFailed => '아직 재개하지 못했어요. 이전 작업이 마무리되는 중일 수 있어요.';

  @override
  String phoneStoppedTask(int task) {
    return '휴대폰 작업 $task 중지됨';
  }

  @override
  String get phoneTaskDrainingHint => '이전 작업이 종료되고 백그라운드 화면이 정리되길 기다리고 있어요.';

  @override
  String get phoneTaskCleanupFailedHint => '백그라운드 화면 정리가 확인되지 않아 휴대폰 제어가 잠시 잠겨 있어요.';

  @override
  String phoneFinishingTask(int task) {
    return '휴대폰 작업 $task 마무리 중';
  }

  @override
  String get phoneCleanupRetry => '정리 다시 시도';

  @override
  String get phoneCleanupRetryFailed => '이전 백그라운드 화면 정리가 여전히 확인되지 않아 화면 점유가 유지되고 있어요.';

  @override
  String get phoneSelfCheckTitle => '휴대폰 제어 점검';

  @override
  String get phoneOperatorModelTitle => '빠른 제어';

  @override
  String get phoneOperatorModelHint =>
      '빠른 모델을 지정해 단계별 조작만 전담시키고(최소 사고 수준) 메인 모델은 목표만 정해요.\n\n메인 모델 자체가 충분히 빠르다면 끄는 편이 더 빨라요.';

  @override
  String get phoneOperatorModelOff => '꺼짐';

  @override
  String get phoneOperatorModelOffDetail => '메인 모델이 직접 휴대폰을 제어해요';

  @override
  String get phoneSelfCheckTechnicalDetails => '기술 상세';

  @override
  String get phoneLocalOcrSummary => '기기 내 인식 · 결과가 모델로 전송될 수 있으며 SDK가 사용 통계를 수집해요.';

  @override
  String get phoneLocalOcrPrivacyDetails => '개인정보 상세';

  @override
  String get phoneSelfCheckPartial => '부분 점검: 관찰된 항목만 결과가 표시돼요';

  @override
  String get phoneTraceSelfCheckScope =>
      '현재 화면을 기기 내에서 연속 3회 읽고 각 타이밍 기록을 저장 후 다시 읽어 검증해요(모델 호출 없음). 위 백그라운드 자가 점검과는 별개예요.';

  @override
  String get phoneTraceSelfCheckTiming =>
      'T는 이번 화면 읽기 시작부터 실제 완료까지의 소요 시간(저장·재읽기 제외), Σ는 3회 읽기 구간의 합, R = T − Σ예요.\n\n구간이 완전하고 순서대로이며 R ≥ 0일 때 합산 검사를 통과해요. 실측 0 ms는 그대로 유지되며 0이 아닌 조건은 별도로 판정해요.';

  @override
  String get phoneSelfCheckScope =>
      '현재 연결된 채널과 임시 백그라운드 화면을 기준으로 점검해요. 앱 실행, 텍스트 입력, 스크린샷, OCR 및 기본 화면 간섭은 테스트하지 않아요. 정리 통과만으로 화면 생성이 성공했다고 단정할 수는 없어요.';

  @override
  String get phoneSelfCheckStart => '점검 시작';

  @override
  String get phoneSelfCheckCancel => '취소 요청';

  @override
  String get phoneSelfCheckRefresh => '상태 새로고침';

  @override
  String get phoneSelfCheckSave => '비식별 보고서 저장';

  @override
  String get phoneSelfCheckSaving => '저장 중…';

  @override
  String get phoneSelfCheckSaved => '보고서를 다운로드/DSH-Go에 저장했어요';

  @override
  String get phoneSelfCheckSaveFailed => '보고서를 저장하지 못했어요.';

  @override
  String get phoneSelfCheckReportHint => '저장을 탭할 때만 내보내요. 고정된 결과만 포함되며 스크린샷, 인식된 텍스트, 로그, 계정 데이터, 실행 ID는 포함되지 않아요.';

  @override
  String phoneSelfCheckRunState(String state) {
    String _temp0 = intl.Intl.selectLogic(state, {
      'idle': '시작 전',
      'running': '부분 점검 진행 중',
      'cleaning': '정리 중 (취소해도 이미 전송된 입력은 되돌릴 수 없음)',
      'done': '점검 종료 · \'기술 상세\'에서 결과 확인',
      'cancelled': '취소됨 · 관찰된 작업 기록은 유지됨',
      'other': '상태 확인 불가',
    });
    return '$_temp0';
  }

  @override
  String phoneSelfCheckStepState(String state) {
    String _temp0 = intl.Intl.selectLogic(state, {
      'not_run': '미실행 / 관찰 없음',
      'running': '진행 중',
      'pass': '관찰 통과',
      'fail': '실패',
      'skipped': '건너뜀',
      'unknown': '미확인',
      'cancelled': '취소됨',
      'other': '미확인',
    });
    return '$_temp0';
  }

  @override
  String phoneSelfCheckStage(String stage) {
    String _temp0 = intl.Intl.selectLogic(stage, {
      'device': '기기 사전 조건',
      'channel': '선택된 채널',
      'display': '임시 백그라운드 화면 생성',
      'input_probe': '터치 수신 확인',
      'launch': '앱 실행',
      'tree': '접근성 트리',
      'tap': '앱 버튼 탭',
      'scroll': '앱 스크롤',
      'back': '앱 뒤로 가기',
      'text_ascii': '고정 ASCII 입력',
      'text_zh': '고정 중국어 입력',
      'capture': '로컬 패턴 캡처',
      'continuity': '제한된 제어 새로고침',
      'main': '제한된 기본 화면 관찰',
      'ocr': '로컬 OCR',
      'cleanup': '엄격 정리',
      'other': '알 수 없는 항목',
    });
    return '$_temp0';
  }

  @override
  String phoneSelfCheckReason(String reason) {
    String _temp0 = intl.Intl.selectLogic(reason, {
      'busy': '휴대폰 또는 채널이 사용 중이에요.',
      'unsupported': '기기 또는 권한 측에서 이 자가 점검을 지원하지 않아요.',
      'cancelled': '요청이 취소되었거나 만료됐어요.',
      'disabled': '휴대폰 제어가 꺼져 있어요.',
      'locked': '기기가 잠겨 있어요.',
      'identity': '기존 실행 또는 채널 식별 정보가 변경됐어요.',
      'invalid': '요청 또는 결과를 검증할 수 없어요.',
      'display': '임시 백그라운드 화면을 확인하지 못했어요.',
      'input': '입력 전달이 확인되지 않았어요. 이미 전송된 입력은 재전송하지 않아요.',
      'cleanup': '리소스 정리가 확인되지 않았어요. 채널을 다시 연결한 뒤 확인해 주세요.',
      'denied': '시스템이 이 작업을 거부했어요.',
      'timeout': '작업 시간이 초과됐어요. 이미 전송된 작업은 계속 완료될 수 있어요.',
      'unavailable': '기기 상태 또는 선택한 채널을 사용할 수 없어요.',
      'target_unavailable': '고정 대상을 확인할 수 없어요. 정리를 마친 뒤 다시 점검해 주세요.',
      'target_changed': '원래 대상이 변경됐어요. 정리만 계속 진행해 주세요.',
      'target_cleanup': '대상 정리가 확인되지 않았어요. 채널을 다시 연결한 뒤 확인해 주세요.',
      'target_main': '대상이 기본 화면에 나타나 후속 단계를 중지했어요. 정리를 완료해 주세요.',
      'target_readback': '고정 대상의 카운트 또는 텍스트 재읽기 결과가 일치하지 않아요. 반복하지 말고 바로 정리를 완료해 주세요.',
      'tree_cleanup': '접근성 트리 정리가 확인되지 않았어요. 채널을 다시 연결한 뒤 확인해 주세요.',
      'target_launch': '대상 실행이 거부되었거나 확인되지 않았어요. 기기를 확인하고 정리를 완료해 주세요.',
      'frame_unavailable': '사용 가능한 로컬 패턴 프레임을 가져오지 못했어요. 정리한 뒤 새 점검을 시작해 주세요.',
      'frame_mismatch': '캡처한 화면이 현재 대상 및 단계와 일치하지 않아요. 정리를 완료해 주세요.',
      'continuity': '제한된 제어 새로고침 시퀀스가 확인되지 않았어요(프레임률 결과가 아니에요).',
      'main_changed': '기본 화면 샘플 지점에 변화가 있었어요(사용자 조작 포함 가능). 정리를 완료해 주세요. 이것만으로 원인을 단정할 수 없어요.',
      'main_unchanged': '제한된 샘플 지점에서는 변화가 없었어요. 샘플 사이 구간의 간섭 여부는 알 수 없어요.',
      'main_incomplete': '기본 화면 샘플이 불완전해 간섭이 없었음을 증명할 수 없어요.',
      'not_installed': '이 점검에는 OCR이 포함되어 있지 않아 인식을 테스트하지 않았어요.',
      'other': '인식할 수 없는 결과를 받았어요.',
    });
    return '$_temp0';
  }

  @override
  String get phoneSelfCheckTargetScope =>
      '임시 백그라운드 화면과 고정 로컬 대상을 사용해 실행, 접근성 트리 및 단일 탭을 검증해요(텍스트, 스크롤, 스크린샷, OCR은 테스트하지 않아요).\n\n기본 화면은 실측 간섭 실패만 기록하며 통과 결론은 내지 않아요. 정리 완료만으로 백그라운드 화면 생성을 증명하지는 않아요.';

  @override
  String get phoneSelfCheckProfileChoice => '다음 점검 모드 선택 (아래 보고서는 바뀌지 않아요)';

  @override
  String phoneSelfCheckProfile(String profile) {
    String _temp0 = intl.Intl.selectLogic(profile, {
      'probe_b': '입력 수신 점검 (B)',
      'target_c1': '고정 대상 점검 (C1)',
      'target_c2': '고정 입력 및 프레임 점검 (C2)',
      'other': '알 수 없는 모드',
    });
    return '$_temp0';
  }

  @override
  String phoneSelfCheckReportProfile(String profile) {
    String _temp0 = intl.Intl.selectLogic(profile, {
      'probe_b': '현재 보고서: 입력 수신 점검 (B)',
      'target_c1': '현재 보고서: 고정 대상 (C1)',
      'target_c2': '현재 보고서: 고정 입력 및 프레임 (C2)',
      'other': '현재 보고서 모드 미확인',
    });
    return '$_temp0';
  }

  @override
  String get phoneSelfCheckTargetC2Scope =>
      '고정 로컬 대상으로 실행, 접근성 트리, 단일 탭, ASCII/중국어 ACTION_SET_TEXT 전체 교체 및 재읽기, 로컬 패턴 캡처, 제한된 제어 새로고침을 검증해요(FPS나 부드러움 테스트가 아니에요).\n\n제한된 기본 화면 샘플만으로 샘플 간 무간섭을 증명할 수 없어요. OCR, 터치 프로브, 스크롤, 뒤로 가기는 테스트하지 않으며, 정리 완료만으로 화면 생성을 증명하지는 않아요.';

  @override
  String phoneTaskWaiting(int taskId) {
    return '작업 $taskId · 리소스 대기 중';
  }

  @override
  String phoneTaskWaitingApp(String packageName, int seconds) {
    return '$packageName 앱을 기다리는 중이에요 ($seconds초 경과).';
  }

  @override
  String phoneTaskWaitingUnknown(int seconds) {
    return '화면 리소스를 기다리는 중이에요(앱 정보 미확인, $seconds초 경과).';
  }

  @override
  String phoneTaskWaitingScreen(String screen, int seconds) {
    return '$screen 대기 중이에요 ($seconds초 경과).';
  }

  @override
  String get phoneTaskMainResource => '기본 화면';

  @override
  String get phoneTaskBackgroundResource => '백그라운드 화면';

  @override
  String get phoneInterruptionTitle => '이전 휴대폰 작업의 종료가 확인되지 않았어요';

  @override
  String get phoneInterruptionLoading => '중단된 작업 기록을 읽는 중…';

  @override
  String get phoneInterruptionStorageError => '작업 종료 기록을 읽거나 저장하지 못했어요. 다시 시도해 주세요. 백그라운드 리소스가 정리됐다는 뜻은 아니에요.';

  @override
  String get phoneInterruptionCorrupt => '이전 작업이 이미 반영됐을 수 있어요. 재구성은 손상된 기록만 복구하며 작업을 다시 실행하지 않아요.';

  @override
  String get phoneInterruptionRebuild => '기록 재구성';

  @override
  String get phoneInterruptionNoticeTitle => '이전 휴대폰 작업이 중간에 중단됐어요';

  @override
  String get phoneInterruptionUnknownAction => '구체적인 작업 기록 없음';

  @override
  String phoneInterruptionHint(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '앱이 종료될 때 $count개의 작업이 끝나지 않아(위는 가장 최근 작업) 작업 결과가 이미 반영되었을 수 있어요. 해당 앱에서 확인해 보세요.',
      one: '앱이 종료될 때 이 작업이 끝나지 않아 작업 결과가 이미 반영되었을 수 있어요. 해당 앱에서 확인해 보세요.',
    );
    return '$_temp0\n휴대폰 제어는 평소처럼 사용할 수 있으며, 이 기록을 지워도 작업이 다시 실행되지 않아요.';
  }

  @override
  String get phoneInterruptionAcknowledge => '확인했어요, 계속 사용';

  @override
  String get phoneInterruptionRetry => '저장 또는 읽기 다시 시도';

  @override
  String get phoneInterruptionActionFailed => '작업 기록이 아직 확인되지 않았어요. 다시 시도해 주세요.';

  @override
  String get phoneLocalOcrTitle => '텍스트 인식';

  @override
  String get phoneAutoDismissTitle => '팝업 자동 닫기';

  @override
  String get phoneAutoDismissSummary => '페이지를 기다릴 때 \'건너뛰기\', \'나중에\', \'확인\' 같은 팝업을 자동으로 탭해 모델 호출을 줄여요.';

  @override
  String get phoneLocalOcrUnknown => '지금은 로컬 텍스트 인식 설정을 읽을 수 없어요. 새로고침한 뒤 다시 시도해 주세요.';

  @override
  String get phoneLocalOcrDisclosure =>
      '인식은 기기 내에서 완료되며 스크린샷과 텍스트는 Google로 전송되지 않아요. Google SDK는 기기 모델, 앱 버전, 소요 시간 같은 통계를 수집해요.';

  @override
  String get phoneLocalOcrDetails =>
      '기본값은 켜짐이에요. 끄면 텍스트 인식 SDK를 로드하거나 초기화하지 않으며 새 인식을 시작하지 않아요(진행 중인 작업은 마무리될 수 있어요). 원격 QR 페어링은 필요할 때 공용 SDK를 독립적으로 초기화할 뿐 텍스트 인식을 켜지 않아요.\n\n스크린샷과 인식된 텍스트는 설정한 모델로 전송될 수 있어요. 꺼도 SDK가 삭제되지는 않으며 이전에 수집된 SDK 통계가 지워지거나 전송이 중단된다고 보장하지 않아요.';

  @override
  String get phoneBackgroundParallelTitle => '백그라운드 작업 한도';

  @override
  String phoneBackgroundParallelStatus(int configured, int effective, int held) {
    return '설정 한도: $configured · 사용 가능: $effective · 사용 중: $held';
  }

  @override
  String get phoneBackgroundParallelDescription => '한도를 낮춰도 실행 중인 작업에는 영향이 없어요. 새 작업은 계속 앱과 기본 화면이 비어 있을 때까지 기다려요.';

  @override
  String phoneBackgroundParallelChoice(int limit) {
    return '백그라운드 작업 슬롯 $limit개';
  }

  @override
  String get phoneBackgroundParallelOff => '백그라운드 채널이 꺼져 있어요. 이 설정을 저장해도 채널이 켜지지는 않아요.';

  @override
  String get phoneBackgroundParallelUnsupported => '이 기기에서는 현재 백그라운드 작업을 사용할 수 없어요.';

  @override
  String get phoneBackgroundParallelConnection => '연결이 완료되어야 새 백그라운드 작업을 받을 수 있어요.';

  @override
  String get phoneBackgroundParallelBusy => '백그라운드 채널을 준비하거나 점검하는 중이라 아직 새 작업을 받을 수 없어요.';

  @override
  String get phoneGateRetest => '이 채널 다시 점검';

  @override
  String get phoneBackgroundParallelSerial => '이 연결은 백그라운드 슬롯 1개를 지원해요. 설정값은 그대로 저장돼요.';

  @override
  String get phoneSkillBundlePublishedUnverified => '파일이 게시됐지만 전체 검증을 통과하지 못했어요. 중복 저장하지 마세요.';

  @override
  String get phoneSkillBundleUnknown => '저장 결과가 확인되지 않았어요. 파일이 이미 기록됐을 수 있으니 중복 저장하지 마세요.';

  @override
  String phoneSkillBundleRevision(String revision) {
    return '경로 버전: $revision';
  }

  @override
  String get phoneSkillReplayReview => '휴대폰 경로 검토';

  @override
  String get phoneSkillReplaySourceChanged => '로컬 세션이나 연결이 변경됐어요. 현재 로컬 대화에서 다시 선택해 주세요.';

  @override
  String get phoneSkillReplayUnavailable => '이 경로는 현재 기기에서 제어 모드로 실행할 수 없어요. 일반 스킬 템플릿으로는 계속 사용할 수 있어요.';

  @override
  String get phoneSkillReplayConfirm => '이 경로와 이번에 선택한 앱을 검토했어요.';

  @override
  String get phoneSkillReplayToComposer => '현재 대화에 넣기';

  @override
  String phoneSkillReplayStartText(String request) {
    return '이 기기에서 휴대폰 경로를 선택하고 검토했어요. mcp__phone__replay만 호출해 주세요(매개변수: $request). 사용할 수 없거나 거부되면 사용자/모델에게 넘기고 일반 작업으로 재생하지 마세요.';
  }

  @override
  String get phoneSkillReplayQueue => '경로 전송 (대기열)';

  @override
  String get phoneSkillReplayQueued => '경로 메시지가 접수되었거나 대기열에 추가됐어요. 아직 실행 성공을 뜻하지는 않아요.';

  @override
  String get phoneSkillReplaySendUncertain => '경로 메시지 전송 결과가 확인되지 않아 자동 재생하지 않았어요. 원래 대화에서 확인해 주세요.';

  @override
  String get phoneIosServiceTitle => 'iOS 자동화 서비스';

  @override
  String get phoneIosServiceHint => '허용 후 필요할 때만 시작되며 작업이 끝나면 자동으로 중지되어 시스템의 \'Automation Running\' 배너도 사라져요.';

  @override
  String get phoneIosSetupHint => 'LocalDevVPN 연결을 유지하세요. 처음 사용할 때 30분 동안 제어를 허용해 주세요.';

  @override
  String get phoneIosReturnHint => '작업이 끝나면 현재 대화로 돌아오고 휴대폰 제어 서비스를 중지해요.';

  @override
  String get phoneIosNeedsSetup => '러너가 준비되지 않았어요. 로컬 엔진과 개발자 환경 설정을 확인해 주세요.';

  @override
  String get phoneTaskResultReady => '작업 완료 · 결과 보기';

  @override
  String get phoneTaskEndedResult => '작업 종료 · 결과 보기';

  @override
  String get phoneBackgroundGuideTitle => '백그라운드 확인 및 복귀';

  @override
  String get phoneBackgroundGuideSubtitle => '확인 카드와 작업 결과를 제때 볼 수 있어요';

  @override
  String get phoneBackgroundGuideBody =>
      '확인이 필요할 때 DSH Go 카드가 팝업으로 표시돼요. 카드를 띄울 수 없으면 알림을 보내거나 앱으로 돌아와요.\n\n시스템 설정에서 휴대폰 제어 알림과 팝업 알림을 허용해 주세요.';

  @override
  String get phoneBackgroundOemHint =>
      '시스템 권한 설정에서 \'백그라운드 팝업 창 표시\'(기기에 따라 이름이 다를 수 있음)를 허용하면 작업이 끝난 뒤 더 매끄럽게 자동 복귀해요.';

  @override
  String get phoneBackgroundReturnHint =>
      '작업이 끝난 뒤 자동으로 돌아오지 않으면 \'작업 완료 · 결과 보기\' 알림을 탭하세요. 시스템이 알림이나 백그라운드 팝업을 차단한 경우 직접 DSH Go로 전환해 주세요.';

  @override
  String get phoneBackgroundGotIt => '알겠어요';

  @override
  String get phoneBackgroundOpenSettings => '시스템 설정 열기';

  @override
  String get phoneBackgroundNotificationBlocked => '휴대폰 제어 알림의 팝업 알림을 허용해 주세요';

  @override
  String get phonePrivilegedUpgrade => '현재 버전에서는 해당 권한 채널을 지원하지 않아요. DSH Go를 업데이트해 주세요.';

  @override
  String get phonePrivilegedSui => 'Sui';

  @override
  String get phonePrivilegedRoot => 'Root';

  @override
  String get phonePrivilegedSuiDescription => 'Sui 모듈 인터페이스를 사용해요. 직접 탭할 때만 권한을 요청해요.';

  @override
  String get phonePrivilegedRootDescription => 'Magisk, KernelSU, APatch를 지원해요. 직접 선택한 뒤에만 처음으로 root 명령을 실행해요.';

  @override
  String get phonePrivilegedRootPrepare => 'root 권한 요청';

  @override
  String get phonePrivilegedRootUnchecked => '확인 안 됨';

  @override
  String get phonePrivilegedGrantRoot => 'root로 권한 부여';

  @override
  String get phonePrivilegedGrantSui => 'Sui로 권한 부여';

  @override
  String get phonePrivilegedGrantSuiPermission => '먼저 Sui 권한을 허용한 뒤 부여';

  @override
  String get phonePrivilegedSuggested => '추천';

  @override
  String get phonePrivilegedRootRiskTitle => 'DSH Go에 root 권한을 부여할까요?';

  @override
  String get phonePrivilegedRootRiskBody =>
      'Magisk, KernelSU 또는 APatch에서 권한 요청 창이 표시돼요. 허용하면 DSH Go가 root 권한으로 백그라운드 서비스를 실행해요.\n\n\'root 채널 유지\'가 켜져 있을 때만 연결이 끊기거나 재부팅된 뒤 자동으로 권한을 다시 요청해요.';

  @override
  String phoneKeepTitle(String mode) {
    String _temp0 = intl.Intl.selectLogic(mode, {
      'shizuku': 'Shizuku 채널 유지',
      'sui': 'Sui 채널 유지',
      'root': 'root 채널 유지',
      'adb': '직접 ADB 채널 유지',
      'other': '이 채널 유지',
    });
    return '$_temp0';
  }

  @override
  String get phoneKeepRootDescription =>
      '연결이 끊기거나 앱을 다시 열거나 휴대폰을 재부팅한 뒤, DSH Go가 스스로 root 관리자에 권한을 다시 요청해요. 허용 여부는 여전히 관리자가 결정해요.';

  @override
  String get phoneKeepSharedDescription =>
      '연결이 끊기거나 앱을 다시 열거나 휴대폰을 재부팅한 뒤, DSH Go가 기존 권한으로 자동 재연결해요. 따로 권한을 요청하지는 않아요.';

  @override
  String get phoneKeepAdbDescription =>
      '연결이 끊기거나 앱을 다시 열거나 휴대폰을 재부팅한 뒤, DSH Go가 기존 페어링 정보로 Wi-Fi에서 자동 재연결해요. \'접근성 자동 복구\' 권한이 있으면 무선 디버깅 켜기도 한 번 시도해요.';

  @override
  String get phoneKeepRestoring => '다시 연결하는 중';

  @override
  String get phoneKeepWaiting => '채널을 사용할 수 있을 때 다시 연결해요';

  @override
  String get phoneKeepWaitingService => '선택한 서비스가 실행되면 다시 연결해요';

  @override
  String get phoneKeepWaitingPermission => '아직 권한이 없어요. 권한을 허용하면 자동으로 연결돼요.';

  @override
  String get phoneKeepWaitingNetwork => 'Wi-Fi에 연결되면 다시 연결해요';

  @override
  String get phoneKeepNotPaired => '아직 페어링되지 않았어요. 먼저 무선 디버깅 페어링을 완료해 주세요.';

  @override
  String get phoneKeepFailed => '연결하지 못했어요. 다음에 앱을 열거나 제어를 시작할 때 다시 시도해요.';

  @override
  String get phoneSkillsTitle => '휴대폰 스킬';

  @override
  String get phoneSkillImport => '휴대폰 스킬 가져오기';

  @override
  String get phoneSkillImportHint => 'UTF-8 인코딩 .md 파일을 선택하세요';

  @override
  String get phoneSkillImportPreview => '가져오기 미리보기';

  @override
  String get phoneSkillImportPreviewHint => '아래 내용이 저장돼요. 가져와도 휴대폰 작업은 실행되지 않아요.';

  @override
  String get phoneSkillImportConfirm => '가져오기 확인';

  @override
  String get phoneSkillImportDone => '휴대폰 스킬을 가져왔어요';

  @override
  String get phoneSkillImportExtension => '.md 파일을 선택해 주세요.';

  @override
  String get phoneSkillImportEncoding => '유효한 UTF-8 텍스트 파일이 아니에요.';

  @override
  String get phoneSkillImportFileTooLarge => '파일이 너무 커요. 최대 96 KiB까지 가능해요.';

  @override
  String get phoneSkillImportTextTooLong => '스킬 텍스트가 너무 길어요. 최대 32,768 UTF-16 코드 단위까지 가능해요.';

  @override
  String get phoneSkillImportReadFailed => '파일을 읽을 수 없어요. 다시 선택해 주세요.';

  @override
  String get phoneSkillImportInvalid => '유효한 휴대폰 스킬 파일이 아니에요. 스킬 정보와 본문 형식을 확인해 주세요.';

  @override
  String get phoneSkillImportDuplicate => '같은 이름의 스킬이 이미 있어 덮어쓰지 않았어요. 파일 안의 스킬 이름을 바꾼 뒤 다시 가져와 주세요.';

  @override
  String get phoneSkillImportCheckList => '저장하는 중 문제가 생겼어요. 먼저 목록에서 스킬이 가져와졌는지 확인해 주세요.';

  @override
  String get phoneSkillsSummaryNone => '완료한 작업이 여기에서 스킬로 만들어져요';

  @override
  String phoneSkillsSummary(int count) {
    return '$count개 학습됨';
  }

  @override
  String phoneSkillsSummaryDrafts(int count, int drafts) {
    return '$count개 학습됨 · 검토 대기 $drafts개';
  }

  @override
  String get phoneSkillsLearn => '완료한 작업에서 학습';

  @override
  String get phoneSkillsLearnHint => '휴대폰 제어로 성공한 작업을 스킬 초안으로 만들어요. 수락해야 실제로 사용해요.';

  @override
  String get phoneSkillsLearnOffHint => '꺼 두면 새 초안을 만들지 않아요. 이미 수락한 스킬은 그대로 사용해요.';

  @override
  String get phoneSkillsTabMine => '내 스킬';

  @override
  String phoneSkillsTabDrafts(int count) {
    return '검토 대기 $count';
  }

  @override
  String get phoneSkillsTabDraftsNone => '검토 대기';

  @override
  String get phoneSkillsEmpty => '아직 학습된 스킬이 없어요. 휴대폰 제어로 작업을 해내면 DSH가 초안을 만들어 수락을 기다려요.';

  @override
  String get phoneSkillsDraftsEmpty => '검토할 초안이 없어요';

  @override
  String get phoneSkillsFootnote => '스킬은 DSH가 참고하는 작업 안내서예요. 다음에 비슷한 일을 할 때 먼저 읽어 보고 움직여요. 자주 쓸수록 더 능숙해져요.';

  @override
  String phoneSkillStateActive(int uses) {
    return '사용 중 · $uses회 사용';
  }

  @override
  String get phoneSkillStateTrial => '시험 중 · 아직 완료 기록 없음';

  @override
  String get phoneSkillStateSuspended => '사용 중지됨';

  @override
  String get phoneSkillStateSuspendedMisses => '사용 중지됨 · 최근 잘 안 됨';

  @override
  String get phoneSkillSourceWritten => '직접 추가함';

  @override
  String get phoneSkillUse => '이 스킬 사용';

  @override
  String get phoneSkillLearnedTitle => 'DSH가 새로운 방법을 배웠어요';

  @override
  String phoneSkillUpdateTitle(String name) {
    return 'DSH가 \'$name\' 스킬을 개선하려고 해요';
  }

  @override
  String get phoneSkillAccept => '수락';

  @override
  String get phoneSkillAcceptUpdate => '변경 사항 수락';

  @override
  String get phoneSkillEditDraft => '편집';

  @override
  String get phoneSkillDiscard => '버리기';

  @override
  String get phoneSkillDiscarded => '초안을 저장하지 않았어요';

  @override
  String phoneSkillAccepted(String name) {
    return '\'$name\' 스킬을 수락했어요. 먼저 시험해 봐요.';
  }

  @override
  String get phoneSkillOpenSource => '해당 대화 보기';

  @override
  String get phoneSkillLegacyTitle => '이전 버전에서 저장됨';

  @override
  String get phoneSkillLegacyHint => '구버전에 저장된 템플릿이에요. DSH가 사용하지 않으므로 삭제해도 돼요.';

  @override
  String get phoneSkillDelete => '스킬 삭제';

  @override
  String phoneSkillDeleteTitle(String name) {
    return '\'$name\' 스킬을 삭제할까요?';
  }

  @override
  String get phoneSkillDeleteBody => '삭제하면 DSH가 이 스킬을 더 이상 사용하지 않아요.';

  @override
  String get phoneSkillRestore => '이전 버전 복원';

  @override
  String get phoneSkillRestored => '이전 버전을 복원했어요';

  @override
  String get phoneSkillUseInChat => '대화에서 사용';

  @override
  String get phoneSkillSaved => '저장됨';

  @override
  String get phoneSkillSectionEntry => '시작 위치';

  @override
  String get phoneSkillSectionSteps => '단계';

  @override
  String get phoneSkillSectionPitfalls => '주의할 점';

  @override
  String get phoneSkillSectionSuccess => '완료 기준';

  @override
  String get phoneSkillSectionHandoff => '멈추고 넘겨줄 때';

  @override
  String get phoneSkillFieldName => '이름';

  @override
  String get phoneSkillFieldDescription => '하는 일';

  @override
  String get phoneSkillFieldWhen => '언제 사용';

  @override
  String get phoneSkillEditHint => '구체적인 이름, 번호, 내용은 <매개변수>처럼 적으면 DSH가 요청에 맞게 채워 넣어요.';

  @override
  String get phoneSkillRecent => '최근 실행';

  @override
  String get phoneSkillRecentNone => '아직 사용 안 함';

  @override
  String get phoneSkillRecentOk => '성공';

  @override
  String get phoneSkillRecentMiss => '실패';

  @override
  String get phoneSkillRecentVoid => '제외';

  @override
  String get phoneSkillRecentSeparator => ', ';

  @override
  String get phoneSkillErrorChanged => '편집하는 동안 이 스킬이 변경되어 덮어쓰지 않았어요. 돌아가서 다시 확인해 주세요.';

  @override
  String get phoneSkillErrorInvalid => '비어 있거나 형식이 맞지 않는 항목이 있어요. 모든 항목을 채운 뒤 다시 저장해 주세요.';

  @override
  String get phoneSkillErrorSensitive => '비밀번호나 인증 코드 같은 민감한 내용이 포함되어 있어요. 제거한 뒤 다시 저장해 주세요.';

  @override
  String get phoneSkillErrorUnavailable => '지금은 휴대폰 스킬을 사용할 수 없어요. 잠시 후 다시 시도해 주세요.';

  @override
  String phoneSkillPromoted(String name) {
    return '\'$name\' 스킬이 작업을 잘 마쳐서 상시 사용으로 전환됐어요';
  }

  @override
  String phoneSkillSuspended(String name) {
    return '\'$name\' 스킬이 최근 잘 작동하지 않아 잠시 중지했어요';
  }

  @override
  String get phoneSkillTurnOn => '다시 켜기';

  @override
  String phoneSkillApps(String apps) {
    return '$apps에서 사용';
  }

  @override
  String get phoneSkillUndo => '실행 취소';

  @override
  String get searchKwPhoneSkills => '휴대폰 스킬,스킬,학습,자동화,저장된 스킬,작업 방법,재생 스크립트,skills';

  @override
  String get phoneSkillScriptTitle => '재생 스크립트';

  @override
  String phoneSkillScriptStepCount(int count) {
    return '$count단계';
  }

  @override
  String get phoneSkillScriptParameters => '매개변수';

  @override
  String get phoneSkillScriptStepsTitle => '단계';

  @override
  String phoneSkillScriptParamFrom(String label) {
    return '\'$label\' 입력란에서 가져옴';
  }

  @override
  String get phoneSkillScriptNote => '성공적으로 마친 작업에서 학습한 스크립트예요. 재생 시 휴대폰에서 순서대로 실행하다가 맞지 않는 단계가 나오면 멈추고 모델에게 이어서 맡겨요.';

  @override
  String get phoneSkillScriptRelearn => '이후 앱이 업데이트됐어요. 다음 재생에서 어긋나면 다시 학습해요.';

  @override
  String phoneSkillStepOpen(String app) {
    return '$app 열기';
  }

  @override
  String phoneSkillStepTap(String target) {
    return '$target 탭';
  }

  @override
  String phoneSkillStepLongPress(String target) {
    return '$target 길게 누르기';
  }

  @override
  String phoneSkillStepType(String target, String text) {
    return '$target에 $text 입력';
  }

  @override
  String phoneSkillStepTypeFocused(String text) {
    return '$text 입력';
  }

  @override
  String get phoneSkillStepSubmit => ' 후 제출';

  @override
  String phoneSkillStepScroll(String dir) {
    return '$dir 스크롤';
  }

  @override
  String phoneSkillStepKey(String key) {
    return '$key 누르기';
  }

  @override
  String phoneSkillStepWait(String condition) {
    return '대기: $condition';
  }

  @override
  String phoneSkillStepCollect(String target) {
    return '$target 내용 수집';
  }

  @override
  String phoneSkillStepCollectUntil(String target, String until) {
    return '$until 표시될 때까지 $target 내용 수집';
  }

  @override
  String get phoneSkillStepRead => '화면 읽기';

  @override
  String get phoneSkillStepOptional => ' (있으면 실행)';

  @override
  String phoneSkillStepExpect(String condition) {
    return '예상 결과: $condition';
  }

  @override
  String phoneSkillConditionExists(String target) {
    return '$target 표시됨';
  }

  @override
  String phoneSkillConditionGone(String target) {
    return '$target 사라짐';
  }

  @override
  String phoneSkillConditionApp(String app) {
    return '$app 열림';
  }

  @override
  String get phoneSkillConditionChanged => '화면 변경됨';

  @override
  String phoneSkillConditionTextEquals(String target, String text) {
    return '$target에 $text 표시됨';
  }

  @override
  String get phoneSkillConditionOr => ' 또는 ';

  @override
  String get phoneSkillConditionAnd => ' 및 ';

  @override
  String phoneSkillQuoted(String text) {
    return '\'$text\'';
  }

  @override
  String get phoneSkillTargetAny => '컨트롤';

  @override
  String get phoneSkillTargetFocused => '현재 입력란';

  @override
  String phoneSkillTargetWithin(String target, String container) {
    return '$container 안의 $target';
  }

  @override
  String phoneSkillTargetIndex(String target, int n) {
    return '$n번째 $target';
  }

  @override
  String get phoneSkillRoleButton => '버튼';

  @override
  String get phoneSkillRoleInput => '입력란';

  @override
  String get phoneSkillRoleList => '목록';

  @override
  String get phoneSkillRoleTab => '탭';

  @override
  String get phoneSkillRoleSwitch => '스위치';

  @override
  String get phoneSkillRoleCheckbox => '체크박스';

  @override
  String get phoneSkillRoleImage => '이미지';

  @override
  String get phoneSkillRoleLink => '링크';

  @override
  String get phoneSkillDirUp => '위로';

  @override
  String get phoneSkillDirDown => '아래로';

  @override
  String get phoneSkillDirLeft => '왼쪽으로';

  @override
  String get phoneSkillDirRight => '오른쪽으로';

  @override
  String get phoneSkillKeyBack => '뒤로 키';

  @override
  String get phoneSkillKeyHome => '홈 키';

  @override
  String get phoneSkillKeyEnter => 'Enter';

  @override
  String phoneSkillConditionGroup(String text) {
    return '($text)';
  }

  @override
  String phoneSkillStepPageCap(int pages) {
    return ', 최대 $pages페이지';
  }

  @override
  String phoneSkillStepScrollIn(String target, String dir) {
    return '$target에서 $dir 스크롤';
  }

  @override
  String get phoneSkillScriptRemove => '자동 재생 중지';

  @override
  String get phoneSkillScriptRemoveTitle => '이 스킬의 자동 재생을 중지할까요?';

  @override
  String get phoneSkillScriptRemoveBody =>
      '스크립트는 삭제되지만 스킬은 남아요. 앞으로는 모델이 한 단계씩 처리해요. 되돌리려면 스킬 상세 화면에서 \'이전 버전 복원\'을 탭하세요.';

  @override
  String get phoneSkillScriptRemoveConfirm => '재생 중지';

  @override
  String get phoneSkillScriptRemoved => '이제 모델이 한 단계씩 처리해요';

  @override
  String get phoneSkillScriptRenameTitle => '매개변수 이름';

  @override
  String get phoneSkillScriptRenameHint => '모델이 재생할 때 이 이름으로 값을 전달해요';

  @override
  String get phoneSkillScriptRenamed => '이름을 변경했어요';

  @override
  String get phoneSkillScriptGone => '이 스킬에는 더 이상 재생 스크립트가 없어요.';

  @override
  String get phoneModeTitle => '확인 방식 선택';

  @override
  String get phoneModeMessage => '설정에서 언제든 변경할 수 있어요';

  @override
  String get phoneModeAsk => '주요 단계에서 먼저 확인';

  @override
  String get phoneModeAskHint => '새 앱 열기, 전송, 삭제, 결제 전에 먼저 물어봐요';

  @override
  String get phoneModeAuto => '전체 자동';

  @override
  String get phoneModeAutoHint => '묻지 않고 방해 없이 끝까지 진행해요';

  @override
  String get phoneModeAutoNoteTitle => '이 작업은 계속 직접 진행해요';

  @override
  String get phoneModeAutoNote =>
      '시스템 설정과 권한 화면, 비밀번호와 인증 코드, DSH Go 자체 조작은 계속 직접 진행해요. 은행·결제 앱은 기본적으로 접근하지 않으며 설정에서 조정할 수 있어요.';

  @override
  String get phoneModeAutoUnlockNote => 'AI가 시스템 설정이나 비밀번호 등을 다루게 하려면 설정 › 휴대폰 제어 › 제한 해제에서 켤 수 있어요.';

  @override
  String get phoneModeConfirmAuto => '전체 자동 켜기';

  @override
  String get phoneYoursTitle => '직접 진행하는 항목';

  @override
  String get phoneYoursSystem => '시스템 설정 및 권한 화면';

  @override
  String get phoneYoursSecrets => '비밀번호 및 인증 코드';

  @override
  String get phoneYoursOwnApp => 'DSH Go 자체 화면';

  @override
  String get phoneYoursDenyList => '앱 규칙에서 \'접근 금지\'로 지정된 앱 (기본적으로 은행·결제 앱 포함)';

  @override
  String get phoneUnlockTitle => '제한 해제';

  @override
  String get phoneUnlockSubtitle => '기본적으로 직접 하던 작업을 AI에게 맡겨요';

  @override
  String get phoneUnlockSystem => '시스템 설정';

  @override
  String get phoneUnlockSystemHint => '권한 화면, 앱 설치 프로그램, 보안 센터, 알림창 포함';

  @override
  String get phoneUnlockSecrets => '비밀번호 및 인증 코드';

  @override
  String get phoneUnlockSecretsHint => '비밀번호, 인증 코드, 결제 비밀번호 입력';

  @override
  String get phoneUnlockOwnApp => 'DSH Go 자체';

  @override
  String get phoneUnlockOwnAppHint => 'DSH Go 화면 읽기 및 열기';

  @override
  String get phoneUnlockBusy => '작업이 진행 중이에요. 끝난 뒤에 켤 수 있어요.';

  @override
  String get phoneUnlockFootnote => '켠 뒤 발생하는 결과는 본인이 책임져요. 필요할 때만 잠시 켜고 사용 후 끄는 것을 권장해요.';

  @override
  String get phoneUnlockBanks => '은행·결제 앱';

  @override
  String get phoneUnlockBanksHint => '앱 규칙에서 조정해요';

  @override
  String get phoneUnlockNone => '모두 꺼짐';

  @override
  String phoneUnlockCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count개 켜짐');
    return '$_temp0';
  }

  @override
  String get phoneUnlockedBadge => '제한 해제됨';

  @override
  String get phoneUnlockConfirmSystemTitle => 'AI가 시스템 설정을 조작하도록 허용할까요?';

  @override
  String get phoneUnlockConfirmSecretsTitle => 'AI가 비밀번호와 인증 코드를 입력하도록 허용할까요?';

  @override
  String get phoneUnlockConfirmOwnAppTitle => 'AI가 DSH Go 자체 화면을 읽도록 허용할까요?';

  @override
  String get phoneUnlockCanTitle => '켜면 AI가 할 수 있는 일';

  @override
  String get phoneUnlockRiskTitle => '발생할 수 있는 위험';

  @override
  String get phoneUnlockDisclaimerTitle => '면책 조항';

  @override
  String get phoneUnlockSystemCan1 => '권한, 접근성, 개발자 옵션을 포함한 시스템 설정 열기 및 변경';

  @override
  String get phoneUnlockSystemCan2 => '설치 프로그램에서 앱 설치, 업데이트 또는 삭제';

  @override
  String get phoneUnlockSystemCan3 => '보안 센터와 알림창에서 탭하기 (알림의 버튼 포함)';

  @override
  String get phoneUnlockSystemRisk1 => '웹페이지, 메시지, 파일 속 악성 지시가 AI를 유도해 보안 기능을 끄거나 다른 앱에 권한을 주거나 앱을 설치하게 할 수 있어요';

  @override
  String get phoneUnlockSystemRisk2 => '잘못 변경된 네트워크, 계정, 보안 설정은 직접 원래대로 돌려놓아야 해요';

  @override
  String get phoneUnlockSecretsCan1 => '비밀번호, 인증 코드, 결제 비밀번호 입력란에 입력';

  @override
  String get phoneUnlockSecretsCan2 => '대화, 문자, 알림에서 본 인증 코드로 로그인이나 본인 인증 완료';

  @override
  String get phoneUnlockSecretsCan3 => '작업 기록에는 ••••로만 표시되며 입력한 내용은 저장하지 않아요';

  @override
  String get phoneUnlockSecretsRisk1 => '악성 지시가 AI를 유도해 인증 코드를 다른 곳에 입력하게 해 타인이 계정에 로그인할 수 있어요';

  @override
  String get phoneUnlockSecretsRisk2 => '의도하지 않은 결제나 송금이 완료될 수 있어요';

  @override
  String get phoneUnlockOwnAppCan1 => 'DSH Go 페이지 열기 (탭과 입력은 여전히 차단돼요)';

  @override
  String get phoneUnlockOwnAppCan2 => 'DSH Go 화면의 대화 내용과 설정 읽기';

  @override
  String get phoneUnlockOwnAppRisk1 => '이 화면의 텍스트에 AI를 오도하는 지시가 숨어 있을 수 있어요';

  @override
  String get phoneUnlockOwnAppRisk2 => '이 화면에 표시된 내용이 모델로 전송돼요';

  @override
  String get phoneUnlockDisclaimer1 => '켜면 AI가 별도 확인 없이 위 작업을 수행할 수 있어요.';

  @override
  String get phoneUnlockDisclaimer2 => 'AI는 웹페이지, 메시지 또는 파일의 내용에 의해 오도될 수 있어요.';

  @override
  String get phoneUnlockDisclaimer3 => '이로 인해 발생하는 계정, 자금, 데이터 또는 기기 손실은 본인 책임이며, DSH Go와 개발자는 책임을 지지 않아요.';

  @override
  String get phoneUnlockDisclaimer4 => '필요할 때만 일시적으로 켜고 사용 후 끄는 것을 권장해요.';

  @override
  String get phoneUnlockDisclaimer5 => '결제 또는 은행 정보가 저장된 기기에서는 켜지 않는 것을 권장해요.';

  @override
  String get phoneUnlockHold => '위험을 이해했으며 켜기';

  @override
  String get phoneUnlockHoldHint => '버튼을 약 1.5초간 길게 누르세요';

  @override
  String phoneUnlockOnNotice(String name) {
    return '\'$name\' 항목이 켜졌어요';
  }

  @override
  String phoneUnlockOffNotice(String name) {
    return '\'$name\' 항목이 꺼졌어요';
  }

  @override
  String get searchKwPhoneUnlock => '제한 해제,잠금 해제,비밀번호,인증 코드,시스템 설정,자체 화면,위험,면책,unlock,lift limits';

  @override
  String get pluginConfigUnsaved => '저장 안 됨';

  @override
  String get pluginConfigSecretSet => '설정됨';

  @override
  String get pluginConfigAdvanced => '고급';

  @override
  String get pluginConfigSearchHint => '설정 검색';

  @override
  String get pluginConfigNoMatch => '일치하는 설정이 없어요';

  @override
  String get pluginConfigOpenWeb => '웹에서 설정';

  @override
  String get pluginConfigOpenWebHint => '플러그인 자체 설정 페이지';

  @override
  String get pluginConfigResetAll => '모두 기본값으로 복원';

  @override
  String get pluginConfigResetAllTitle => '모두 기본값으로 복원할까요?';

  @override
  String get pluginConfigReset => '복원';

  @override
  String pluginConfigChanges(int count) {
    return '변경 $count건';
  }

  @override
  String get pluginConfigAppliesOnReload => '저장하면 플러그인을 다시 불러와요';

  @override
  String get pluginConfigSaving => '저장 중…';

  @override
  String get pluginConfigReloading => '다시 불러오는 중…';

  @override
  String get pluginConfigApplied => '적용됐어요';

  @override
  String get pluginConfigFailed => '적용되지 않았어요';

  @override
  String get pluginConfigRestored => '이전 설정으로 복원했어요';

  @override
  String get pluginConfigStopped => '적용되지 않았고 이전 설정도 복원하지 못했어요';

  @override
  String get pluginConfigRestore => '이전 설정 복원';

  @override
  String get pluginConfigDiscard => '변경 버리기';

  @override
  String get pluginConfigNotStarted => '플러그인이 시작되지 않았어요';

  @override
  String get pluginConfigNone => '설정할 항목이 없어요';

  @override
  String get pluginConfigInvalidOperation => '이 변경 사항은 적용할 수 없어요';

  @override
  String get pluginConfigGone => '플러그인이 더 이상 실행 중이 아니어서 새로고침했어요';

  @override
  String get pluginConfigUnknown => '연결이 끊겨 설정을 다시 불러왔어요';

  @override
  String get pluginConfigUnsupported => '여기서는 아직 설정할 수 없어요';

  @override
  String get pluginConfigSecretUnbound => '플러그인 지원이 필요해요';

  @override
  String get pluginConfigListFailed => '플러그인 목록을 불러오지 못했어요. 나중에 다시 시도해 주세요';

  @override
  String get pluginConfigListUpdating => '플러그인 목록을 업데이트하고 있어요. 잠시 후 다시 시도해 주세요';

  @override
  String get pluginConfigFixed => '설정 파일로 고정됨';

  @override
  String get pluginConfigFixedNote => '설정 파일에 고정되어 있어 여기서는 확인만 할 수 있어요';

  @override
  String get pluginConfigReadOnly => '읽기 전용';

  @override
  String pluginConfigEntryTitle(String bundle, String entry) {
    return '$bundle · $entry';
  }

  @override
  String get pluginConfigNameSpeechToText => '음성 인식';

  @override
  String get pluginConfigNameSenseVoice => 'SenseVoice 인식';

  @override
  String get pluginConfigNameSpeechApi => '음성 변환 API';

  @override
  String get pluginConfigNameTranslator => '번역 서비스';

  @override
  String get pluginConfigNameSessionIndex => '세션 인덱스';

  @override
  String get pluginConfigNameSessionSearchTool => '세션 검색 도구';

  @override
  String get pluginConfigNameTerminalService => '터미널 서비스';

  @override
  String get pluginConfigNameTerminalBash => 'Bash 터미널';

  @override
  String get pluginConfigNameTerminalPwsh => 'PowerShell 터미널';

  @override
  String get pluginConfigNameTerminalTools => '터미널 도구';

  @override
  String get pluginConfigNameWorktree => '워크트리 관리';

  @override
  String get pluginConfigNameWorktreeTools => '워크트리 도구';

  @override
  String get pluginConfigNameRalphWorkflow => '워크플로 엔진';

  @override
  String get pluginConfigNameRalphTools => 'Ralph 도구';

  @override
  String get plugInputRequired => '이 항목을 입력해 주세요';

  @override
  String get plugInputInvalidValue => '유효하지 않은 값이에요';

  @override
  String get plugInputNumber => '유효한 숫자를 입력해 주세요';

  @override
  String plugInputBounds(String min, String max) {
    return '$min–$max 사이의 값을 입력해 주세요';
  }

  @override
  String plugInputLength(int min, int max) {
    return '$min–$max자로 입력해 주세요';
  }

  @override
  String get plugInputPattern => '형식이 올바르지 않아요';

  @override
  String get plugInputDate => '유효한 날짜를 선택해 주세요';

  @override
  String get plugInputTime => '유효한 시간을 선택해 주세요';

  @override
  String get plugInputUnavailable => '여기서는 이 구성 요소를 지원하지 않아요';

  @override
  String get plugInputNoPassword => '플러그인에서는 비밀번호 입력란을 사용할 수 없어요';

  @override
  String get plugInputBadBinding => '입력 바인딩은 data 하위의 필드 경로여야 해요';

  @override
  String get plugInputDuplicateBinding => '한 필드에는 하나의 입력 구성 요소만 바인딩할 수 있어요';

  @override
  String get plugInputNamedPattern => '내장 형식 검사 패턴만 지원해요';

  @override
  String get plugInputNestedForm => '폼은 중첩할 수 없어요';

  @override
  String get plugInputSubmitMissing => '폼에 제출 동작이 없어요';

  @override
  String get plugInputTooLarge => '내용이 너무 길어요. 줄인 뒤 다시 시도해 주세요';

  @override
  String get plugInputCheckFields => '표시된 항목을 확인해 주세요';

  @override
  String get plugInputFailed => '저장되지 않았어요. 다시 시도해 주세요';

  @override
  String get plugInputSubmit => '저장';

  @override
  String get plugInputChoose => '선택';

  @override
  String get plugInputPrevious => '이전';

  @override
  String get plugInputNext => '다음';

  @override
  String plugInputDecrease(String label) {
    return '$label 감소';
  }

  @override
  String plugInputIncrease(String label) {
    return '$label 증가';
  }

  @override
  String plugInputRating(String label, int value, int max) {
    return '$label: $max점 중 $value점';
  }

  @override
  String get plugInputFormula => '수식이 올바르지 않거나 한도를 초과했어요';

  @override
  String get plugInputDatePicker => '플러그인 날짜';

  @override
  String get plugInputTimePicker => '플러그인 시간';

  @override
  String get plugInputChoices => '플러그인 옵션';

  @override
  String get plugInputGestureRequired => '이 효과는 사용자가 직접 탭해야 실행돼요';

  @override
  String get seamsTitle => '앱 내 인터페이스';

  @override
  String get seamsOverlay => '채팅 오버레이';

  @override
  String get seamsOverlayNote => '채팅 화면 위에 유지되며, 메모리가 부족하면 자동으로 자리를 비워요';

  @override
  String get seamsSidebarPage => '사이드바 항목';

  @override
  String get seamsSettingsPage => '플러그인 설정 페이지';

  @override
  String get seamsDetailPage => '플러그인 상세 확장';

  @override
  String get pluginsOperationHostChanged => '호스트가 바뀌어 작업을 실행하지 않았어요';

  @override
  String get pluginsReloadLocal => '엔진 재시작 후 다시 불러오기';

  @override
  String get pluginsReloadInterrupts => '실행 중인 작업이 중단돼요';

  @override
  String pluginsReloadConfirm(String name) {
    return '\'$name\' 플러그인을 다시 불러올까요?';
  }

  @override
  String get pluginsReloadExplanation => '로컬 엔진을 재시작해 플러그인을 다시 불러와요. 실행 중인 작업은 중단돼요.';

  @override
  String get pluginsReloadProceed => '재시작 및 다시 불러오기';

  @override
  String get pluginsReloadRequested => '엔진 재시작을 요청했어요';

  @override
  String get pluginsReloadChanged => '호스트 또는 플러그인 상태가 바뀌었어요. 다시 시도해 주세요.';

  @override
  String get pluginsReloadFailed => '엔진을 재시작하지 못했어요. 엔진 로그를 확인해 주세요.';

  @override
  String get pluginsFile => '파일';

  @override
  String get pluginsChat => '채팅';

  @override
  String get pluginsImage => '이미지';

  @override
  String get pluginsNamespaceDefaultModel => '기본 모델';

  @override
  String get pluginsNamespaceDefaultPreset => '기본 프리셋';

  @override
  String get pluginsNamespaceAgent => '에이전트';

  @override
  String get pluginsNamespaceSubagent => '서브 에이전트';

  @override
  String get pluginsNamespaceSubagentModels => '서브 에이전트 모델';

  @override
  String get pluginsNamespaceDeepSeekModel => 'DeepSeek 모델';

  @override
  String get pluginsNamespaceAccountModel => 'DeepSeek 계정 모델';

  @override
  String get pluginsNamespaceCustomModels => '사용자 지정 모델 서비스';

  @override
  String get pluginsNamespaceNetwork => '인터넷 연결';

  @override
  String get pluginsNamespaceWebSearch => '웹 검색';

  @override
  String get pluginsNamespaceSearchApi => '웹 검색 API';

  @override
  String get pluginsNamespaceCommands => '명령어 실행';

  @override
  String get pluginsNamespacePermissions => '권한';

  @override
  String get pluginsNamespaceChatLog => '채팅 로그';

  @override
  String get pluginsNamespaceThinkingTranslation => '사고 과정 번역';

  @override
  String get pluginsNamespaceTranslation => '번역';

  @override
  String get pluginsNamespaceLanguage => '언어';

  @override
  String get pluginsNamespaceWebAppearance => '웹 외관';

  @override
  String get pluginsNamespaceWebChat => '웹 채팅';

  @override
  String get pluginsNamespaceWebInput => '웹 입력';

  @override
  String get pluginsNamespaceWebSettings => '웹 설정';

  @override
  String get pluginsNamespaceWebGeneral => '웹 일반';

  @override
  String get pluginsNamespaceAutoReview => '자동 리뷰';

  @override
  String get pluginsNamespaceAgentTeam => '에이전트 팀';

  @override
  String get pluginsNamespaceVoiceInput => '음성 입력';

  @override
  String get pluginsOfficialPlugin => '공식 플러그인';

  @override
  String get pluginsLocalUnshareable => '로컬에 설치되어 공유할 수 없어요';

  @override
  String pluginsIncludesPresets(String names) {
    return '\'$names\' 프리셋 포함';
  }

  @override
  String get pluginsSecretsUnshareable => '비밀 키가 포함되어 공유할 수 없어요';

  @override
  String pluginsLineCount(int count) {
    return '$count줄';
  }

  @override
  String get pluginsEmptyValue => '비어 있음';

  @override
  String get pluginsOnValue => '켜짐';

  @override
  String get pluginsOffValue => '꺼짐';

  @override
  String get pluginsOfficialUnavailable => '이 호스트에는 해당 공식 플러그인이 없어요';

  @override
  String get pluginsEnabled => '활성화됨';

  @override
  String get pluginsVersionMismatch => '공유된 버전과 달라요';

  @override
  String get pluginsCurrentVersion => '현재 버전';

  @override
  String get pluginsNewVersion => '새 버전';

  @override
  String pluginsAddedWith(String title) {
    return '\'$title\' 항목과 함께 추가됨';
  }

  @override
  String pluginsApplyAfterInstall(String detail) {
    return '플러그인 설치 후 적용 · $detail';
  }

  @override
  String get pluginsSettingsReadFailed => '이 호스트의 설정을 읽지 못했어요';

  @override
  String get pluginsSettingUnavailable => '이 호스트에는 해당 설정이 없어요';

  @override
  String get pluginsSettingsReadOnly => '이 호스트의 설정은 읽기 전용이에요';

  @override
  String get pluginsImportLocal => '로컬 파일에서 가져오기';

  @override
  String pluginsImportLocalConfirm(String name, String version) {
    return '패키지: $name · 버전: $version\n\n플러그인 코드는 로컬 엔진에서 실행돼요. 신뢰할 수 있는 출처의 패키지만 설치해 주세요.';
  }

  @override
  String get pluginsImportLocalInvalid => 'npm pack으로 생성한 .tgz DSH 플러그인 패키지를 선택해 주세요.';

  @override
  String get pluginsImportLocalTooLarge => '플러그인 패키지가 너무 커요. 압축 파일 최대 32 MB, 압축 해제 후 최대 128 MB까지 지원해요.';

  @override
  String get pluginsImportLocalReadFailed => '플러그인 패키지를 읽거나 저장하지 못했어요. 파일을 다시 선택해 주세요.';

  @override
  String get pluginsImportLocalOnly => '이 기기로만 가져올 수 있어요';

  @override
  String get pluginsReplaceSkill => '같은 이름의 스킬 덮어쓰기';

  @override
  String get pluginsReplaceContent => '기존 내용 덮어쓰기';

  @override
  String get pluginsSafeModeInstallBlocked => '안전 모드에서는 플러그인을 설치할 수 없어요';

  @override
  String get pluginsHostInstallBlocked => '여기서는 이 호스트에 플러그인을 설치할 수 없어요';

  @override
  String get pluginsInstallFailed => '설치에 실패했어요';

  @override
  String get pluginsAfterRestart => '재시작 후 적용돼요';

  @override
  String get pluginsPhoneSkillNotCarried => '파일을 가져왔어요. 휴대폰 스킬은 공유 시 함께 적용되지 않으므로 이 기기에서 다시 학습해야 해요';

  @override
  String get pluginsSettingsChanged => '설정이 방금 변경됐어요';

  @override
  String get pluginsWriteFailed => '기록하지 못했어요';

  @override
  String get pluginsHostUnreachable => '호스트에 연결할 수 없어요';

  @override
  String get pluginsFileWriteFailed => '파일을 저장하지 못했어요';

  @override
  String get pluginsProfileTitle => 'DSH Go 설정';

  @override
  String get pluginsGistTokenInvalid => 'GitHub 토큰이 유효하지 않거나 Gist 권한이 없어요';

  @override
  String pluginsGistCreateHttpFailed(int status) {
    return 'Gist를 만들지 못했어요 (HTTP $status)';
  }

  @override
  String get pluginsGistCreateFailed => 'Gist를 만들지 못했어요';

  @override
  String get pluginsGitHubUnreachable => 'GitHub에 연결할 수 없어요';

  @override
  String get pluginsGitHubTimeout => 'GitHub 연결 시간이 초과됐어요';

  @override
  String get pluginsGistNotFound => '이 Gist를 찾을 수 없어요';

  @override
  String get pluginsGistNoProfile => '이 Gist에는 가져올 수 있는 설정이 없어요';

  @override
  String get pluginsGistReadFailed => 'Gist를 읽지 못했어요';

  @override
  String get pluginsListReadFailed => '플러그인 목록을 불러오지 못했어요';

  @override
  String get pluginsReadingPlugins => '플러그인 불러오는 중…';

  @override
  String get pluginsDshOfficial => 'DSH 공식';

  @override
  String get pluginsOfficialToggleOnly => '공식 구성 요소는 켜고 끄기만 가능하며 제거할 수 없어요. 이 호스트의 모든 채팅에 적용돼요';

  @override
  String get pluginsOfficial => '공식';

  @override
  String get pluginsNoThirdParty => '아직 설치된 서드파티 플러그인이 없어요';

  @override
  String get pluginsPluginsDescription => '플러그인으로 DSH에 도구, 메모리, 모델을 추가할 수 있어요';

  @override
  String get pluginsBrowseMarket => '플러그인 마켓 둘러보기';

  @override
  String get pluginsLoading => '불러오는 중';

  @override
  String get pluginsIslandClosed => '플러그인 인터페이스가 닫혔어요';

  @override
  String get pluginsReopen => '다시 열기';

  @override
  String pluginsOpenBrowserHost(String host) {
    return '브라우저에서 $host 주소를 열까요?';
  }

  @override
  String get pluginsSearch => '플러그인 검색';

  @override
  String get pluginsMarketLoading => '플러그인 디렉터리를 불러오는 중…';

  @override
  String get pluginsMarketLoadFailed => '플러그인 디렉터리를 열지 못했어요';

  @override
  String get pluginsMarketInvalid => '디렉터리 형식이 올바르지 않아요';

  @override
  String get pluginsAll => '전체';

  @override
  String pluginsMarketCount(int count, String source) {
    return '플러그인 $count개 · $source 제공';
  }

  @override
  String get pluginsHideWeb => '웹 플러그인 숨기기';

  @override
  String pluginsShowWebCount(int count) {
    return '웹 플러그인 $count개 표시';
  }

  @override
  String get pluginsNoCategoryPlugins => '이 카테고리에 플러그인이 없어요';

  @override
  String pluginsNoSearchResults(String query) {
    return '\'$query\'에 대한 검색 결과가 없어요';
  }

  @override
  String pluginsFailureDetails(String title) {
    return '$title · 탭하여 보기';
  }

  @override
  String get pluginsFeatured => '추천';

  @override
  String pluginsInstalledRemoteRestart(String name, String host) {
    return '\'$name\' 플러그인을 설치했어요. $host에서 DSH를 재시작하면 적용돼요.';
  }

  @override
  String pluginsInstalledNamed(String name) {
    return '\'$name\' 플러그인을 설치했어요';
  }

  @override
  String get pluginsInstallCancelled => '설치를 취소했어요';

  @override
  String pluginsInstallFailureNamed(String name, String reason) {
    return '\'$name\' $reason';
  }

  @override
  String get pluginsRestartRequired => '엔진 재시작 필요';

  @override
  String pluginsRestartExplanation(String name) {
    return '엔진을 재시작하면 \'$name\' 플러그인이 적용돼요. 진행 중인 답변은 중단돼요.';
  }

  @override
  String get pluginsRestartEngine => '엔진 재시작';

  @override
  String get pluginsAllowBuildScripts => '빌드 스크립트를 허용할까요?';

  @override
  String get pluginsBuildScriptPackages => '다음 패키지가 설치 중에 스크립트를 실행해요:';

  @override
  String pluginsBuildScriptWarning(String host) {
    return '스크립트는 $host에서 DSH 권한으로 실행되며 파일을 읽고 쓰거나 네트워크에 접근할 수 있어요.\n\n이 플러그인을 신뢰하는 경우에만 허용해 주세요.';
  }

  @override
  String get pluginsThisDevice => '이 기기';

  @override
  String get pluginsAllowRetry => '허용 후 재시도';

  @override
  String pluginsUpdateNamed(String name) {
    return '\'$name\' 플러그인을 업데이트할까요?';
  }

  @override
  String pluginsUninstallNamed(String title) {
    return '\'$title\' 플러그인을 제거할까요?';
  }

  @override
  String pluginsUninstallExplanation(String host) {
    return '$host에서 이 플러그인을 제거해요. 데이터와 설정은 그대로 유지돼요.';
  }

  @override
  String get pluginsThisHost => '이 호스트';

  @override
  String get pluginsUninstall => '제거';

  @override
  String pluginsUninstalledNamed(String title) {
    return '\'$title\' 플러그인을 제거했어요';
  }

  @override
  String get pluginsRestartNow => '지금 재시작';

  @override
  String get pluginsUninstallFailed => '제거하지 못했어요';

  @override
  String get pluginsThatComputer => '해당 컴퓨터';

  @override
  String get pluginsCommandAfterInstall => '설치 후 해당 컴퓨터에서 DSH를 재시작한 뒤 여기로 돌아와 새로고침해 주세요';

  @override
  String get pluginsError => '오류';

  @override
  String get pluginsInventoryTitle => '플러그인 인벤토리';

  @override
  String get pluginsGlobalPlugins => '전역 플러그인';

  @override
  String get pluginsAgentPresets => '에이전트 프리셋';

  @override
  String get pluginsInventoryReadFailed => '플러그인 인벤토리를 불러오지 못했어요';

  @override
  String pluginsComponentCount(int count) {
    return '구성 요소 $count개';
  }

  @override
  String pluginsEnabledCount(int count) {
    return '$count개 활성화됨';
  }

  @override
  String pluginsErrorCount(int count) {
    return '오류 $count개';
  }

  @override
  String get pluginsNoPlugins => '플러그인이 없어요';

  @override
  String get pluginsNoMatchingPlugins => '일치하는 플러그인이 없어요';

  @override
  String get pluginsPresetLoadFailed => '이 프리셋을 불러오지 못했어요';

  @override
  String get pluginsPresetNoPlugins => '이 프리셋에 포함된 플러그인이 없어요';

  @override
  String get pluginsStandard => '표준';

  @override
  String get pluginsMinimal => '최소';

  @override
  String pluginsDefaultPresetName(String name) {
    return '$name (기본값)';
  }

  @override
  String get pluginsSystemComponents => '시스템 구성 요소';

  @override
  String pluginsCount(int count) {
    return '$count개';
  }

  @override
  String get pluginsSource => '출처';

  @override
  String get pluginsDisableCondition => '비활성화 조건';

  @override
  String get pluginsProvidedByPreset => '프리셋에서 제공';

  @override
  String get pluginsDetailsTitle => '플러그인 상세';

  @override
  String pluginsPackageInfoError(String error) {
    return '패키지 정보 오류: $error';
  }

  @override
  String get pluginsInstalling => '설치 중';

  @override
  String get pluginsGet => '받기';

  @override
  String get pluginsLoadingCannotCancel => '플러그인을 불러오고 있어요. 이 단계에서는 취소할 수 없어요.';

  @override
  String get pluginsInstallDuration => '1~2분 정도 걸려요. 이 페이지를 나가도 괜찮아요.';

  @override
  String get pluginsViewInstallLogs => '설치 로그 보기';

  @override
  String get pluginsViewDetails => '상세 보기';

  @override
  String get pluginsCopyCommand => '명령어 복사';

  @override
  String get pluginsCommandCopied => '명령어를 복사했어요';

  @override
  String get pluginsMissingFiles => '플러그인 파일이 누락됐어요. 다시 설치하면 해결돼요.';

  @override
  String get pluginsNotDshPlugin => 'DSH 플러그인이 아니어서 불러올 수 없어요';

  @override
  String get pluginsIncompatible => '현재 DSH 버전과 호환되지 않아 불러오지 않았어요';

  @override
  String pluginsRequiresDshVersion(String requiredVersion, String currentVersion) {
    return 'DSH $requiredVersion 버전이 필요해요 (현재 $currentVersion). 불러오지 않았어요';
  }

  @override
  String pluginsLoadFailure(String reason) {
    return '불러오기 실패: $reason';
  }

  @override
  String get pluginsUnknownReason => '알 수 없는 이유';

  @override
  String pluginsBundleProblem(String reason) {
    return '문제 발생: $reason';
  }

  @override
  String pluginsRefreshFailure(String reason) {
    return '새로고침 실패: $reason';
  }

  @override
  String get pluginsTitle => '플러그인';

  @override
  String get pluginsRefresh => '새로고침';

  @override
  String get pluginsMarketTitle => '플러그인 마켓';

  @override
  String get pluginsConnectToManage => '엔진에 연결한 뒤 플러그인을 관리할 수 있어요';

  @override
  String get pluginsSafeModeOperationsBlocked => '안전 모드에서는 플러그인을 설치하거나 제거할 수 없어요';

  @override
  String pluginsRelayToggleOnly(String host) {
    return '$host · 릴레이 연결에서는 켜고 끄기만 가능해요. 설치는 해당 컴퓨터에서 진행해 주세요.';
  }

  @override
  String get pluginsInstallThisPhone => '설치 대상: 이 기기';

  @override
  String pluginsInstallHost(String host) {
    return '설치 대상: $host';
  }

  @override
  String get pluginsOfflineDescription => '엔진이 실행되면 설치된 플러그인이 표시돼요. 플러그인 마켓은 지금도 둘러볼 수 있어요.';

  @override
  String get pluginsIconChanged => '앱 아이콘을 선택했어요. 홈 화면으로 돌아가면 반영돼요.';

  @override
  String get pluginsIconChangeFailed => '아이콘을 변경하지 못했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get pluginsTheme => '테마';

  @override
  String get pluginsAppearance => '외관';

  @override
  String get pluginsColors => '색상';

  @override
  String get pluginsFeatureIcons => '기능 아이콘';

  @override
  String get pluginsAppIcon => '앱 아이콘';

  @override
  String get pluginsPet => '펫';

  @override
  String get pluginsCustomColor => '사용자 지정';

  @override
  String pluginsColorLabel(String label) {
    return '색상: $label';
  }

  @override
  String get pluginsCoral => '코랄';

  @override
  String get pluginsRouge => '루즈';

  @override
  String get pluginsOchre => '오커';

  @override
  String get pluginsMoss => '모스';

  @override
  String get pluginsLake => '레이크';

  @override
  String get pluginsIndigo => '인디고';

  @override
  String get pluginsHue => '색조';

  @override
  String get pluginsWallpaper => '배경화면';

  @override
  String get pluginsFollowWallpaper => '배경화면 색상 따라가기';

  @override
  String get pluginsAllowHighPower => '백그라운드 고전력 소비 허용';

  @override
  String pluginsVivoBatteryPath(String app) {
    return '배터리 › 백그라운드 전력 소비 관리 › $app';
  }

  @override
  String get pluginsXiaomiBatterySetting => '배터리 절약: 제한 없음';

  @override
  String pluginsXiaomiBatteryPath(String app) {
    return '앱 관리 › $app › 배터리 절약';
  }

  @override
  String get pluginsHuaweiBatterySetting => '백그라운드 활동 허용';

  @override
  String pluginsHuaweiBatteryPath(String app) {
    return '배터리 › 앱 실행 관리 › $app';
  }

  @override
  String get pluginsOppoBatterySetting => '백그라운드 활동 허용';

  @override
  String pluginsOppoBatteryPath(String app) {
    return '배터리 › 앱 배터리 관리 › $app';
  }

  @override
  String get pluginsSamsungBatterySetting => '배터리: 제한 없음';

  @override
  String pluginsSamsungBatteryPath(String app) {
    return '애플리케이션 › $app › 배터리';
  }

  @override
  String get pluginsVivoBatteryStep => '\'백그라운드 고전력 소비 허용\' 켜기';

  @override
  String pluginsXiaomiBatteryFullPath(String app) {
    return '앱 설정 › 앱 관리 › $app › 배터리 절약 › 제한 없음';
  }

  @override
  String get pluginsXiaomiAutostart => '같은 페이지에서 \'자동 시작\' 켜기';

  @override
  String get pluginsHuaweiBatteryStep => '\'자동으로 관리\'를 끄고 \'백그라운드 활동 허용\' 켜기';

  @override
  String get pluginsOppoBatteryStep => '\'백그라운드 활동 허용\' 켜기';

  @override
  String get pluginsSamsungBatteryStep => '\'제한 없음\' 선택';

  @override
  String get pluginsBackgroundTitle => '백그라운드 실행';

  @override
  String get pluginsBackgroundDescription => '백그라운드에서도 채팅이 끝까지 완료되도록 유지해요';

  @override
  String get pluginsSystem => '시스템';

  @override
  String get pluginsSystemBatteryOptimization => '시스템 배터리 최적화';

  @override
  String get pluginsTurnedOff => '꺼짐';

  @override
  String get pluginsNotTurnedOff => '켜짐';

  @override
  String get pluginsStayOnline => '온라인 유지';

  @override
  String get pluginsKeepEngineNotification => '\'엔진 실행 중\' 알림 유지';

  @override
  String pluginsLockInRecents(String app) {
    return '최근 앱 목록에서 $app 잠금';
  }

  @override
  String get pluginsPhoneBrands => '기기 브랜드별 안내';

  @override
  String get pluginsOtherBrands => '기타 브랜드';

  @override
  String pluginsConnectedHost(String host) {
    return '연결됨 ($host)';
  }

  @override
  String pluginsConnectionError(String error) {
    return '연결 실패: $error';
  }

  @override
  String get pluginsConnecting => '연결 중';

  @override
  String get pluginsDiagnosticsCopied => '진단 정보를 복사했어요';

  @override
  String get pluginsDiagnostics => '진단';

  @override
  String get pluginsDiagnosticsDescription => '문제 제보 시 함께 첨부해 주세요. API 키와 토큰은 포함되지 않아요.';

  @override
  String get pluginsRuntime => '런타임';

  @override
  String get pluginsArchitecture => '아키텍처';

  @override
  String get pluginsBundledVersion => '내장 버전';

  @override
  String get pluginsInstalledVersion => '설치된 버전';

  @override
  String get pluginsErrorLabel => '오류';

  @override
  String get pluginsConnection => '연결';

  @override
  String get pluginsAddress => '주소';

  @override
  String get pluginsClient => '클라이언트';

  @override
  String get pluginsConfigured => '설정됨';

  @override
  String get pluginsExport => '내보내기';

  @override
  String get pluginsCopyDiagnostics => '진단 정보 복사';

  @override
  String get pluginsDiagnosticsContents => '버전 및 연결 상태만 포함';

  @override
  String get pluginsNotificationsPartlyBlocked => '일부 시스템에서 차단됨';

  @override
  String get pluginsNotificationsBlocked => '시스템에서 차단됨';

  @override
  String get pluginsTurnedOn => '켜짐';

  @override
  String get pluginsNotifications => '알림';

  @override
  String get pluginsNotificationSettingsFailed => '시스템 설정을 열지 못했어요. 설정 › 앱 › DSH Go › 알림에서 직접 켜 주세요.';

  @override
  String get pluginsSystemNotificationsOff => '시스템 알림이 꺼져 있어요';

  @override
  String get pluginsBackgroundNoAlerts => '백그라운드 실행 중에는 알림을 받을 수 없어요';

  @override
  String get pluginsApprovalNotificationsOff => '\'승인 대기\' 알림이 꺼져 있어요';

  @override
  String get pluginsBackgroundNoApprovalAlerts => '백그라운드 실행 중에는 승인이 필요한 작업 알림이 오지 않아요';

  @override
  String get pluginsDoneNotificationsOff => '\'턴 완료\' 알림이 꺼져 있어요';

  @override
  String get pluginsBackgroundNoDoneAlerts => '백그라운드 실행 중에는 작업 완료나 오류 알림이 오지 않아요';

  @override
  String get pluginsFailedNotificationsOff => '\'오류 알림\'이 꺼져 있어요';

  @override
  String get pluginsBackgroundNoFailedAlerts => '백그라운드 실행 중에는 작업 오류 알림이 오지 않아요';

  @override
  String get pluginsSendTestNotification => '테스트 알림 보내기';

  @override
  String get pluginsSendTestNotificationSubtitle => '소리, 배너, 잠금 화면 알림이 정상 작동하는지 확인해요';

  @override
  String get pluginsSendTestAction => '테스트';

  @override
  String get pluginsTestNotificationTitle => '테스트 알림';

  @override
  String get pluginsTestNotificationBody => '알림, 소리, 배너가 정상적으로 작동하고 있어요';

  @override
  String get pluginsTestNotificationPublic => 'DSH 알림 테스트';

  @override
  String get pluginsTestNotificationSent => '테스트 알림을 보냈어요';

  @override
  String get pluginsTestNotificationBlocked => '시스템 알림이 꺼져 있어 테스트 알림을 표시할 수 없어요';

  @override
  String get pluginsTurnOn => '켜기';

  @override
  String get pluginsNotificationsDescription => '답변이 완료되거나 확인이 필요할 때 알려 드려요';

  @override
  String get pluginsAllowNotifications => '알림 허용';

  @override
  String get pluginsNotificationsAndBanners => '시스템 알림 및 상단 배너';

  @override
  String get pluginsAlerts => '알림 유형';

  @override
  String get pluginsRemoteAlertsRequirement => '원격 호스트 알림을 받으려면 앱이 실행되고 연결된 상태여야 해요';

  @override
  String get pluginsTurnComplete => '턴 완료';

  @override
  String get pluginsReplyPreview => '답변 앞부분 미리보기 포함';

  @override
  String get pluginsErrorOrStopped => '오류 또는 중단';

  @override
  String get pluginsErrorOrStoppedDescription => '요청 실패, 엔진 재시작 또는 중단 시';

  @override
  String get pluginsApprovalDescription => '명령어 실행, 파일 수정 등 승인이 필요할 때';

  @override
  String get pluginsQuestions => '질문 도착';

  @override
  String get pluginsQuestionsDescription => 'AI가 답변을 기다리고 있을 때';

  @override
  String get pluginsSystemSettings => '시스템 설정';

  @override
  String get pluginsLockScreenPrivacy => '잠금 화면에 채팅 내용 숨기기';

  @override
  String get pluginsSoundBannerLockScreen => '소리, 배너 및 잠금 화면';

  @override
  String get pluginsEnableFloatingNotifications => '배너가 뜨지 않으면 \'플로팅 알림\'을 켜 주세요';

  @override
  String get pluginsPersonalPreferences => '개인 설정';

  @override
  String get pluginsPreferencesDescription => '새 채팅에서 여기에 적은 지침을 따라 답변해요';

  @override
  String get pluginsPreferencesHint => '예: 한국어로 답변해 주세요. 주로 Flutter를 작성해요.';

  @override
  String get pluginsSaving => '저장 중';

  @override
  String get pluginsShareLink => '링크 공유';

  @override
  String get pluginsInstallPlugin => '플러그인 설치';

  @override
  String get pluginsImportProfile => '설정 가져오기';

  @override
  String get pluginsImportTo => '가져올 대상';

  @override
  String get pluginsInstallTo => '설치 대상';

  @override
  String get pluginsVerification => '검증';

  @override
  String get pluginsSize => '크기';

  @override
  String get pluginsVerified => '검증됨';

  @override
  String get pluginsVerificationMismatch => '검증 불일치';

  @override
  String get pluginsCannotVerify => '검증 불가';

  @override
  String get pluginsVerifying => '검증 중';

  @override
  String get pluginsPresets => '프리셋';

  @override
  String get pluginsSkills => '스킬';

  @override
  String get pluginsAdded => '추가됨';

  @override
  String get pluginsModified => '수정됨';

  @override
  String get pluginsNoChanges => '변경 없음';

  @override
  String get pluginsUnavailable => '사용 불가';

  @override
  String get pluginsHostProfileReadFailed => '이 호스트의 설정을 읽지 못했어요';

  @override
  String get pluginsAlreadyMatches => '이 호스트는 이미 동일하게 설정되어 있어요';

  @override
  String get pluginsUnsuccessful => '실패';

  @override
  String get pluginsSkipped => '건너뜀';

  @override
  String get pluginsView => '보기';

  @override
  String get pluginsImport => '가져오기';

  @override
  String get pluginsHostPluginsReadFailed => '이 호스트의 플러그인을 읽지 못했어요';

  @override
  String pluginsUpdateTo(String version) {
    return '$version 버전으로 업데이트';
  }

  @override
  String pluginsImportCount(int count) {
    return '$count개 항목 가져오기';
  }

  @override
  String get pluginsImporting => '가져오는 중';

  @override
  String get pluginsInstallingActive => '설치 중';

  @override
  String pluginsImportFailedCount(int count) {
    return '$count개 항목 실패';
  }

  @override
  String get pluginsCouldNotInstall => '설치하지 못했어요';

  @override
  String get pluginsEngineRestartToApply => '엔진을 재시작하면 적용돼요';

  @override
  String pluginsRemoteRestartToApply(String host) {
    return '$host에서 DSH를 재시작하면 적용돼요';
  }

  @override
  String pluginsImportedCount(int count) {
    return '$count개 항목을 가져왔어요';
  }

  @override
  String get pluginsLocalPluginUnshareable => '로컬에 설치된 플러그인은 공유할 수 없어요';

  @override
  String get pluginsSharePlugin => '플러그인 공유';

  @override
  String pluginsPluginCount(int count) {
    return '플러그인 $count개';
  }

  @override
  String pluginsSettingsCount(int count) {
    return '설정 $count개';
  }

  @override
  String pluginsPresetCount(int count) {
    return '프리셋 $count개';
  }

  @override
  String pluginsSkillCount(int count) {
    return '스킬 $count개';
  }

  @override
  String get pluginsNothingSelected => '선택된 항목 없음';

  @override
  String get pluginsNext => '다음';

  @override
  String get pluginsNothingToShare => '공유할 항목이 없어요';

  @override
  String get pluginsProfileReadFailed => '설정을 읽지 못했어요';

  @override
  String get pluginsShareProfile => '설정 공유';

  @override
  String pluginsFileCount(int count) {
    return '파일 $count개';
  }

  @override
  String get pluginsShareNeedsUpdate => '이 항목을 열려면 앱을 업데이트해야 해요';

  @override
  String get pluginsShareUnusable => '이 공유 코드는 사용할 수 없어요';

  @override
  String get pluginsShareDamaged => '이 공유 코드는 불완전하거나 손상됐어요';

  @override
  String get pluginsShareFileReadFailed => '이 파일을 읽지 못했어요';

  @override
  String get pluginsShareOpenFailed => '이 공유 코드를 열지 못했어요';

  @override
  String get pluginsPluginShareTitle => 'DSH Go 플러그인';

  @override
  String get pluginsShareSheetOpenFailed => '공유 창을 열지 못했어요';

  @override
  String get pluginsSavePermissionDenied => '저장공간 권한이 없어 저장하지 못했어요';

  @override
  String get pluginsQrCode => 'QR 코드';

  @override
  String get pluginsSaveAsFile => '파일로 저장';

  @override
  String get pluginsGistLinkReady => 'Gist 링크를 만들었어요';

  @override
  String get pluginsTooLargeShareFile => '내용이 많아 파일로 공유해요';

  @override
  String get pluginsGenerateLink => '링크 생성';

  @override
  String get pluginsGitHubToken => 'GitHub 토큰';

  @override
  String get pluginsGistPermissionNeeded => 'gist 권한이 필요해요';

  @override
  String get pluginsGenerateGistLink => 'Gist로 링크 생성';

  @override
  String get pluginsShareQrCode => '공유 코드 QR 코드';

  @override
  String pluginsUpdateCurrentWarning(String to) {
    return '업데이트 시 현재 버전을 먼저 제거한 뒤 $to 버전을 설치해요.\n\n설치에 실패하면 플러그인이 제거되므로 직접 다시 설치해야 해요.';
  }

  @override
  String pluginsUpdateVersionWarning(String from, String to) {
    return '업데이트 시 $from 버전을 먼저 제거한 뒤 $to 버전을 설치해요.\n\n설치에 실패하면 플러그인이 제거되므로 직접 다시 설치해야 해요.';
  }

  @override
  String pluginsUninstalledRestartLocal(String title) {
    return '\'$title\' 플러그인을 제거했어요. 엔진을 재시작하면 완전히 삭제돼요.';
  }

  @override
  String pluginsUninstalledRestartRemote(String title, String host) {
    return '\'$title\' 플러그인을 제거했어요. $host에서 DSH를 재시작하면 완전히 삭제돼요.';
  }

  @override
  String get pluginsEnableFailed => '활성화하지 못했어요';

  @override
  String get pluginsDisableFailed => '비활성화하지 못했어요';

  @override
  String get pluginsEnabledRestartLocal => '활성화했어요. 엔진을 재시작하면 적용돼요.';

  @override
  String pluginsEnabledRestartRemote(String host) {
    return '활성화했어요. $host에서 DSH를 재시작하면 적용돼요.';
  }

  @override
  String get pluginsDisabledRestartLocal => '비활성화했어요. 엔진을 재시작하면 적용돼요.';

  @override
  String pluginsDisabledRestartRemote(String host) {
    return '비활성화했어요. $host에서 DSH를 재시작하면 적용돼요.';
  }

  @override
  String pluginsRelayCommandInstruction(String host) {
    return 'DSH Remote 릴레이 연결에서는 플러그인 켜고 끄기만 지원해요. $host 터미널에서 다음 명령어를 실행해 주세요:';
  }

  @override
  String get pluginsPermissionLocalThirdParty =>
      '플러그인은 워크스페이스 샌드박스 제한 없이 DSH 권한으로 실행되며 파일 읽기/쓰기, 명령어 실행, API 키 및 허용된 휴대폰 저장공간 접근이 가능해요.\n서드파티 제공 플러그인으로 DSH 공식 검토를 거치지 않았어요.';

  @override
  String get pluginsPermissionLocalTrusted =>
      '플러그인은 워크스페이스 샌드박스 제한 없이 DSH 권한으로 실행되며 파일 읽기/쓰기, 명령어 실행, API 키 및 허용된 휴대폰 저장공간 접근이 가능해요.\n신뢰하는 플러그인만 설치해 주세요.';

  @override
  String get pluginsPermissionRemoteThirdParty =>
      '플러그인은 워크스페이스 샌드박스 제한 없이 DSH 권한으로 실행되며 파일 읽기/쓰기, 명령어 실행 및 API 키 접근이 가능해요.\n서드파티 제공 플러그인으로 DSH 공식 검토를 거치지 않았어요.';

  @override
  String get pluginsPermissionRemoteTrusted =>
      '플러그인은 워크스페이스 샌드박스 제한 없이 DSH 권한으로 실행되며 파일 읽기/쓰기, 명령어 실행 및 API 키 접근이 가능해요.\n신뢰하는 플러그인만 설치해 주세요.';

  @override
  String pluginsSelectedQrCount(int count) {
    return '$count개 선택됨 · QR 코드 생성 가능';
  }

  @override
  String pluginsSelectedFileCount(int count) {
    return '$count개 선택됨 · 파일로 공유';
  }

  @override
  String get pluginsListSeparator => ', ';

  @override
  String pluginsActionFailure(String action, String reason) {
    return '$action: $reason';
  }

  @override
  String pluginsInventorySemantics(String title, String status) {
    return '$title, $status';
  }

  @override
  String pluginsSettingsChanges(String shown, int count) {
    return '$shown 외 총 $count건';
  }

  @override
  String get pluginsLoadStatus => '불러오기 상태';

  @override
  String get pluginsLoadPartial => '일부 적용됨';

  @override
  String get pluginsLoadFailed => '불러오기 실패';

  @override
  String get pluginsLoadNotReady => '준비되지 않음';

  @override
  String get pluginsLoadMetadata => '메타데이터 진단';

  @override
  String pluginsLoadRunningCount(int running, int total) {
    return '구성 요소 $total개 중 $running개 실행 중';
  }

  @override
  String get pluginsLoadUnreported => '상태 보고 안 됨';

  @override
  String get pluginsLoadNoRuntimeDetail => '호스트가 런타임 오류 상세 정보를 반환하지 않았어요. 엔진 로그를 확인해 주세요.';

  @override
  String get pluginsLoadRemoteLogs => '이 호스트에서 엔진 로그를 확인해 주세요.';

  @override
  String get pluginsWorkshopSection => '워크숍 작품';

  @override
  String pluginsWorkshopCount(int count) {
    return '워크숍 작품 $count개';
  }

  @override
  String get pluginsWorkshopNotFound => '워크숍 목록에서 찾을 수 없어요';

  @override
  String get pluginsWorkshopUnavailable => '현재 워크숍에서 설치할 수 없어요';

  @override
  String get pluginsWorkshopNeedHostForPlugins => '플러그인을 설치할 수 있는 호스트에 연결해 주세요';

  @override
  String get pluginsWorkshopShareTitle => '셋업 공유';

  @override
  String get pluginsWorkshopShareDefaultName => '내 셋업';

  @override
  String get pluginsWorkshopShareNameHint => '컬렉션 이름 (선택)';

  @override
  String get pluginsWorkshopKindPet => '픽셀 펫';

  @override
  String get pluginsWorkshopKindCompanion => '컴패니언';

  @override
  String get pluginsWorkshopKindTheme => '테마 팩';

  @override
  String get pluginsWorkshopInstallFailed => '워크숍에서 설치하지 못했어요';

  @override
  String get connectorsTitle => '커넥터 및 MCP';

  @override
  String get connectorsEntrySubtitle => '공식 커넥터 계정과 호스트의 MCP 서버';

  @override
  String get connectorsHint => 'Feishu, DingTalk 같은 공식 커넥터와 호스트에서 실행 중인 MCP 서버예요. 커넥터를 열어 계정에 로그인해 주세요.';

  @override
  String get connectorsAccounts => '계정';

  @override
  String get connectorsServers => 'MCP 서버';

  @override
  String get connectorsEmpty => '아직 커넥터나 MCP 서버가 없어요';

  @override
  String get connectorsEmptyHint => '플러그인에서 Feishu, DingTalk, Notion 같은 공식 커넥터를 켜거나 호스트 설정에 MCP 서버를 추가해 주세요';

  @override
  String get connectorsFailed => '작업에 실패했어요. 다시 시도해 주세요';

  @override
  String get connectorsActions => '추가 작업';

  @override
  String get connectorsProbe => '연결 테스트';

  @override
  String get connectorsRestart => '재시작';

  @override
  String get connectorsStateConnected => '연결됨';

  @override
  String get connectorsStateConnecting => '연결 중';

  @override
  String get connectorsStateAuthorize => '인증 필요';

  @override
  String get connectorsStateFailed => '오류';

  @override
  String get connectorsStateStopped => '중지됨';

  @override
  String get connectorsRemoved => '설정에서 삭제했지만 정리가 완전히 끝나지 않았어요';

  @override
  String connectorsProbeOk(int ms) {
    return '연결됐어요 (${ms}ms 소요)';
  }

  @override
  String get connectorsProbeFailed => '연결하지 못했어요';

  @override
  String connectorsTools(int count) {
    return '도구 $count개 제공';
  }

  @override
  String get connectorsToolsTruncated => '도구가 많아 일부만 표시했어요';

  @override
  String connectorsStateTools(int count) {
    return '연결됨 · 도구 $count개';
  }

  @override
  String get connectorsStateCredentials => '자격 증명 누락';

  @override
  String get plugslotsSurfaceComposerTools => '플러스 패널 도구';

  @override
  String get plugslotsSurfaceSessionActions => '채팅 작업';

  @override
  String get plugslotsSurfaceTurnNote => '턴 메모';

  @override
  String get plugslotsSurfaceComposerActions => '입력창 버튼';

  @override
  String get plugslotsSurfaceMessageActions => '메시지 메뉴';

  @override
  String get plugslotsSurfaceComposerStrip => '상태 표시줄';

  @override
  String get plugslotsSurfacePanel => '패널';

  @override
  String get plugslotsNativeUi => '네이티브 UI';

  @override
  String plugslotsIssueCount(int count) {
    return '문제 $count건';
  }

  @override
  String get plugslotsAllGood => '정상';

  @override
  String plugslotsViewSize(String size) {
    return '뷰 $size';
  }

  @override
  String plugslotsInvokeMs(int ms) {
    return '응답 $ms ms';
  }

  @override
  String get plugslotsLastView => '최근 뷰';

  @override
  String get plugslotsLastInvoke => '최근 응답';

  @override
  String get plugslotsProblems => '문제';

  @override
  String get plugslotsNoProblems => '문제가 없어요';

  @override
  String plugslotsWantsDraft(String plugin) {
    return '\'$plugin\' 플러그인이 입력창 내용을 읽으려고 해요';
  }

  @override
  String plugslotsWantsClipboard(String plugin) {
    return '\'$plugin\' 플러그인이 클립보드를 읽으려고 해요';
  }

  @override
  String plugslotsWantsBoth(String plugin) {
    return '\'$plugin\' 플러그인이 입력창 내용과 클립보드를 읽으려고 해요';
  }

  @override
  String get plugslotsWantsWhen => '탭할 때만 읽어요';

  @override
  String get plugslotsAllow => '허용';

  @override
  String plugslotsNoResponse(String plugin) {
    return '\'$plugin\' 플러그인이 응답하지 않아요';
  }

  @override
  String plugslotsFailed(String plugin) {
    return '\'$plugin\' 플러그인에 오류가 발생했어요';
  }

  @override
  String get plugslotsNeedsChat => '먼저 채팅을 열어 주세요';

  @override
  String plugslotsFromPlugin(String plugin) {
    return '\'$plugin\' 제공';
  }

  @override
  String get plugslotsPanelOffline => '플러그인에 연결할 수 없어요';

  @override
  String plugslotsIssueTooMany(int max) {
    return '최대 $max개까지 표시하고 나머지는 숨겨요';
  }

  @override
  String plugslotsIssueTrimmed(int max) {
    return '$max자를 초과해 일부를 잘랐어요';
  }

  @override
  String plugslotsIssueNeedsApp(String version) {
    return 'DSH Go $version 이상 버전이 필요해요';
  }

  @override
  String get plugslotsIssueNewerProtocol => '앱 업데이트가 필요해요';

  @override
  String get plugslotsIssueUnknownIcon => '알 수 없는 아이콘이라 기본 아이콘으로 표시했어요';

  @override
  String plugslotsIssueUnknownEffect(String name) {
    return '\'$name\' 효과는 지원하지 않아요';
  }

  @override
  String get plugslotsIssueLate => '탭한 지 3초가 지나 응답이 와서 무시했어요';

  @override
  String get plugslotsIssueHttps => 'https 링크만 지원해요';

  @override
  String plugslotsIssueUnknownPage(String page) {
    return '\'$page\' 페이지가 없어요';
  }

  @override
  String get plugslotsIssueThrottled => '알림이 너무 잦아 건너뛰었어요';

  @override
  String plugslotsIssueInvoke(String message) {
    return '호출 실패: $message';
  }

  @override
  String plugslotsIssueStream(String message) {
    return '데이터 오류: $message';
  }

  @override
  String get plugslotsIssueMissing => '필수 항목이 비어 있어요';

  @override
  String get plugslotsIssueDuplicate => 'id가 중복되어 건너뛰었어요';

  @override
  String get plugslotsIssueNoPlacement => '표시할 위치가 없어요';

  @override
  String plugslotsWantsMessage(String plugin) {
    return '\'$plugin\' 플러그인이 이 답변을 읽으려고 해요';
  }

  @override
  String get plugslotsCodeInvalidManifest => '선언이 잘못되어 네이티브 UI를 비활성화했어요';

  @override
  String get plugslotsCodeInvalidField => '형식이 올바르지 않아 건너뛰었어요';

  @override
  String get plugslotsCodeUnknownField => '알 수 없는 필드라 무시했어요';

  @override
  String get plugslotsCodeUnknownSurface => '이 위치는 아직 지원하지 않아 무시했어요';

  @override
  String get plugslotsCodeTooMany => '항목이 너무 많아 초과분은 숨겼어요';

  @override
  String get plugslotsCodeTooLong => '텍스트가 너무 길어 일부를 잘랐어요';

  @override
  String get plugslotsCodeNoHandler => '플러그인이 아직 이 항목을 처리하지 않아 숨겼어요';

  @override
  String get plugslotsCodeUndeclared => '목록에 선언되지 않은 항목이 등록되어 무시했어요';

  @override
  String get plugslotsCodeViewFile => '뷰 파일을 읽을 수 없어요';

  @override
  String get plugslotsCodeBadEffect => '액션 형식이 잘못되어 건너뛰었어요';

  @override
  String plugslotsCodeViolation(int count) {
    return '오류 $count회';
  }

  @override
  String get plugslotsCodeDegraded => '오류가 너무 많아 다음 시작 때까지 비활성화했어요';

  @override
  String get plugslotsCodeTimeout => '플러그인이 제시간에 응답하지 않았어요';

  @override
  String get plugslotsCodeRateLimited => '너무 빠르게 탭했어요';

  @override
  String get plugslotsCodeNotFound => '플러그인이 비활성화되었거나 찾을 수 없어요';

  @override
  String get plugslotsCodePluginError => '플러그인 오류가 발생했어요';

  @override
  String get plugslotsCodeInvalidView => '뷰가 올바르지 않아요';

  @override
  String get plugslotsCodeLimit => '구독이 너무 많아요';

  @override
  String get plugslotsCodeOther => '기타 문제';

  @override
  String get plugslotsCodeUnknownEffect => '지원하지 않는 액션이라 건너뛰었어요';

  @override
  String get plugslotsNotDone => '완료되지 않았어요';

  @override
  String get plugslotsWorking => '진행 중';

  @override
  String get plugslotsTapToCancel => '탭하여 취소';

  @override
  String get plugslotsCodeTooManyPending => '아직 2개의 작업이 진행 중이에요';

  @override
  String get plugslotsCodeNoStream => '연결이 끊어졌어요';

  @override
  String plugslotsVoiceAsk(String plugin) {
    return '\'$plugin\' 플러그인이 말소리를 감지하도록 허용할까요?';
  }

  @override
  String get plugslotsVoiceWhen => '읽기 중에 말을 시작하면 즉시 멈춰요. 음성은 휴대폰에서만 감지하며 저장하거나 전송하지 않아요';

  @override
  String get plugslotsVoiceDeny => '허용 안 함';

  @override
  String get plugslotsVoiceSwitch => '말소리 감지';

  @override
  String get plugslotsPickerUnavailable => '이 기기에서는 파일 선택을 지원하지 않아요';

  @override
  String get plugslotsPickerBusy => '먼저 현재 진행 중인 파일 선택을 완료해 주세요';

  @override
  String plugslotsPickerLimit(int count) {
    return '파일은 최대 $count개까지 선택할 수 있어요 (개당 8 MiB, 총 16 MiB)';
  }

  @override
  String get plugslotsPickerFailed => '플러그인에 파일을 전달하지 못했어요. 다시 시도해 주세요';

  @override
  String get plugslotsWebPlacesTitle => 'DSH Web 인터페이스';

  @override
  String get plugslotsPlaceBesideComposer => '입력창 옆';

  @override
  String get plugslotsPlaceHeader => '채팅 상단 바';

  @override
  String get plugslotsPlaceMessages => '메시지 내부';

  @override
  String get plugslotsPlaceOverlay => '오버레이';

  @override
  String get plugslotsPlaceSidebar => '사이드바';

  @override
  String get plugslotsPlaceRightbar => '오른쪽 사이드바';

  @override
  String get plugslotsPlaceFiles => '파일 미리보기';

  @override
  String get plugslotsPlaceSettings => '설정';

  @override
  String get plugslotsPlacePlugins => '플러그인 페이지';

  @override
  String get plugslotsPlaceNewChat => '새 채팅';

  @override
  String get plugslotsPlaceElsewhere => '기타 위치';

  @override
  String get plugslotsPlaceUnknown => '전용 웹 인터페이스';

  @override
  String get plugslotsChatEntry => '플러그인';

  @override
  String plugslotsChatWebFrom(String names) {
    return '웹 플러그인 · $names';
  }

  @override
  String get plugViewInvalid => '플러그인 뷰에 오류가 있어요';

  @override
  String get plugViewEmpty => '아직 데이터가 없어요';

  @override
  String get plugViewImageUnavailable => '이미지를 표시할 수 없어요';

  @override
  String get plugViewUnavailableList => '목록을 표시할 수 없어요';

  @override
  String get plugViewUnavailableKeyValue => '상세 정보를 표시할 수 없어요';

  @override
  String get plugViewUnavailableProgress => '진행률을 표시할 수 없어요';

  @override
  String get plugViewUnavailableTable => '표를 표시할 수 없어요';

  @override
  String get plugViewUnavailableActions => '버튼을 표시할 수 없어요';

  @override
  String plugViewFrom(String name) {
    return '$name 제공';
  }

  @override
  String plugViewUnknownTone(String value) {
    return '알 수 없는 tone 값 \'$value\'을(를) 무시했어요. 사용 가능: good, warn, bad, info, muted';
  }

  @override
  String plugViewBadActionId(String value) {
    return '잘못된 액션 id \'$value\' 때문에 이 요소는 탭할 수 없어요';
  }

  @override
  String plugViewBadAction(String shape) {
    return '액션은 id 문자열 또는 $shape 형식이어야 해요. 무시했어요';
  }

  @override
  String plugViewArgsLimit(int limit) {
    return '액션 인자가 $limit바이트를 초과해 무시했어요';
  }

  @override
  String plugViewUnknownIcon(String value) {
    return '알 수 없는 아이콘 \'$value\' 대신 기본 아이콘으로 표시해요';
  }

  @override
  String plugViewExpectedItems(String shape) {
    return '$shape 형식의 항목으로 구성된 배열이어야 해요';
  }

  @override
  String plugViewSkippedItem(String shape) {
    return '$shape 형식이어야 해서 이 항목을 건너뛰었어요';
  }

  @override
  String get plugViewBadMax => 'max는 0보다 큰 숫자여야 해요. 기본값 100으로 적용해요';

  @override
  String plugViewColumnLimit(int first, int second) {
    return '$first열로 최대 허용($second열)을 초과했어요';
  }

  @override
  String plugViewFirstColumns(int limit) {
    return '앞의 $limit열만 표시해요';
  }

  @override
  String plugViewFirstRows(int limit) {
    return '앞의 $limit행만 표시해요';
  }

  @override
  String get plugViewOnePrimary => '뷰 하나에는 기본 버튼이 하나만 들어갈 수 있어 일반 버튼으로 표시해요';

  @override
  String get plugViewBadImageSource => '이미지는 플러그인 리소스(asset:<경로>, png/jpg/webp/gif) 또는 data:image/… URL만 지원해요';

  @override
  String get plugViewBadAspect => 'aspect는 0.25에서 4 사이의 숫자여야 해서 무시했어요';

  @override
  String plugViewImageTooLarge(int limit) {
    return 'data: 이미지가 $limit바이트를 초과했어요';
  }

  @override
  String get plugViewImageDecode => '이미지를 디코딩할 수 없어요 (PNG, JPEG, WebP, GIF만 지원)';

  @override
  String get plugViewImagePixels => '이미지 크기가 한도를 초과했어요 (한 변 최대 4096px, 총 400만 화소)';

  @override
  String plugViewTooDeep(int limit) {
    return 'JSON 중첩이 $limit단계를 초과했어요';
  }

  @override
  String get plugViewV2Content => '플러그인 콘텐츠';

  @override
  String plugViewVersionFallback(String version) {
    return '뷰 버전 $version은(는) 아직 지원하지 않아 호환 모드로 표시해요';
  }

  @override
  String plugViewStyleInvalid(String values) {
    return '유효하지 않은 스타일이에요. 지원 값: $values';
  }

  @override
  String get plugViewStyleReserved => '이 스타일은 앱에서 예약되어 있어 무시했어요';

  @override
  String get plugViewStyleContainerOnly => '이 스타일은 stack과 row에서만 사용할 수 있어요';

  @override
  String get plugViewStyleTextOnly => '이 스타일은 text, metric, callout에서만 사용할 수 있어요';

  @override
  String plugViewContrastAdjusted(String mode, String before, String after, String minimum) {
    return '$mode: 대비 $minimum:1 이상을 맞추기 위해 $before에서 $after(으)로 보정했어요';
  }

  @override
  String get plugViewRichLimit => '서식 있는 텍스트가 한도를 초과해 일부를 잘랐어요';

  @override
  String plugViewBadTrend(int max) {
    return 'trend에는 2–$max개의 숫자(null 허용)가 필요해 무시했어요';
  }

  @override
  String plugViewGalleryPicture(int index) {
    return '$index번 이미지';
  }

  @override
  String get pullRequestRowTitle => 'PR';

  @override
  String get pullRequestDraft => '초안';

  @override
  String get pullRequestMerged => '병합됨';

  @override
  String get pullRequestClosed => '닫힘';

  @override
  String get pullRequestOpen => '열림';

  @override
  String pullRequestChecksShort(int passed, int total) {
    return 'CI $passed/$total';
  }

  @override
  String get pullRequestConflicts => '충돌 있음';

  @override
  String get pullRequestChangesRequested => '수정 요청됨';

  @override
  String get pullRequestApproved => '승인됨';

  @override
  String get pullRequestReviewRequired => '검토 필요';

  @override
  String get pullRequestSignInValue => '로그인하여 보기';

  @override
  String get pullRequestNoAccessValue => '저장소 접근 불가';

  @override
  String get pullRequestRateLimitedValue => 'GitHub 요청 제한';

  @override
  String get pullRequestCiFailing => '일부 검사 실패';

  @override
  String get pullRequestCiRunning => '검사 실행 중';

  @override
  String get pullRequestCiPassing => '모든 검사 통과';

  @override
  String get pullRequestCiCancelled => '검사 취소됨';

  @override
  String get pullRequestChecks => '검사';

  @override
  String pullRequestChecksFailed(int count) {
    return '$count건 실패';
  }

  @override
  String pullRequestChecksRunning(int count) {
    return '$count건 실행 중';
  }

  @override
  String pullRequestChecksPassed(int count) {
    return '$count건 통과';
  }

  @override
  String pullRequestChecksCancelled(int count) {
    return '$count건 취소됨';
  }

  @override
  String pullRequestChecksSkipped(int count) {
    return '$count건 건너뜀';
  }

  @override
  String get pullRequestChecksNone => '이 커밋에는 검사가 없어요';

  @override
  String get pullRequestChecksTruncated => '처음 100개 항목만 표시했어요';

  @override
  String pullRequestChecksShowRest(int count) {
    return '나머지 $count개 보기';
  }

  @override
  String get pullRequestChecksHideRest => '접기';

  @override
  String get pullRequestReview => '리뷰';

  @override
  String get pullRequestReviewNone => '아직 리뷰가 없어요';

  @override
  String get pullRequestReviewWaiting => '리뷰 대기 중';

  @override
  String get pullRequestMerge => '병합 가능 여부';

  @override
  String get pullRequestMergeReady => '병합 가능';

  @override
  String get pullRequestMergeConflicts => '충돌이 있어 먼저 해결해야 해요';

  @override
  String get pullRequestMergeBlocked => '브랜치 보호 규칙으로 차단됨';

  @override
  String pullRequestMergeBehind(String base) {
    return '$base보다 뒤처짐';
  }

  @override
  String get pullRequestMergeUnknown => 'GitHub에서 아직 확인 중이에요';

  @override
  String get pullRequestOpenOnGitHub => 'GitHub에서 열기';

  @override
  String get pullRequestOpenFailed => '브라우저를 열지 못했어요';

  @override
  String get pullRequestRefresh => '새로고침';

  @override
  String get pullRequestStale => '지금 GitHub에 연결할 수 없어 마지막으로 조회한 내용을 보여 드려요.';

  @override
  String pullRequestRateLimited(String time) {
    return '로그인하지 않으면 GitHub에서 같은 네트워크당 시간당 60회만 허용해요($time에 초기화). 로그인하면 시간당 5,000회까지 사용할 수 있어요.';
  }

  @override
  String pullRequestSignInNeeded(String repo) {
    return '$repo 저장소는 비공개일 수 있어요. PR과 검사를 보려면 GitHub에 로그인해 주세요.';
  }

  @override
  String pullRequestNoAccess(String login, String repo) {
    return 'GitHub 계정 @$login으로는 $repo 저장소에 접근할 수 없어요. 조직 저장소라면 GitHub에서 이 앱을 승인하거나 권한이 있는 계정으로 전환해 주세요.';
  }

  @override
  String get pullRequestSignIn => 'GitHub 로그인';

  @override
  String get pullRequestSwitchAccount => '다른 계정 사용';

  @override
  String pullRequestSignedIn(String login) {
    return 'GitHub 계정 @$login(으)로 조회됨';
  }

  @override
  String get pullRequestAnonymous => 'GitHub 미로그인: 공개 저장소만 볼 수 있으며 네트워크당 시간당 60회로 제한돼요';

  @override
  String get pullRequestSignOut => '로그아웃';

  @override
  String get pullRequestSignInTitle => 'GitHub에 로그인하여 PR 보기';

  @override
  String get pullRequestSignInLead =>
      '로그인하면 비공개 저장소의 PR과 CI도 볼 수 있어요. GitHub의 repo 권한에는 쓰기도 포함되지만 이 앱은 PR, 검사, 리뷰 읽기만 사용해요. 토큰은 이 기기에만 저장되며 api.github.com으로만 전송돼요. 원할 때 GitHub의 \'Settings › Applications\'에서 해지할 수 있어요.';

  @override
  String get readListUpdating => '업데이트 중 · 이전 결과';

  @override
  String get readListOffline => '오프라인 · 이전 결과';

  @override
  String get readListFailed => '업데이트되지 않음 · 이전 결과';

  @override
  String get remoteDshMode => '인스턴스 관리';

  @override
  String get remoteManaged => '관리형 DSH';

  @override
  String get remoteAttachOnly => '기존 DSH';

  @override
  String get remoteAgentsOnly => 'Agent 전용';

  @override
  String get remoteManagedHelp => '앱에서 관리하는 DSH를 자동으로 시작하거나 재사용해요. 재사용할 수 없는 기존 인스턴스는 자동으로 교체하지 않아요.';

  @override
  String get remoteAttachOnlyHelp => '원격 127.0.0.1의 지정 포트에만 포워딩하며, DSH를 시작·중지·재시작하지 않아요.';

  @override
  String get remoteAgentsOnlyConnected => 'SSH 연결됨(Agent 전용)';

  @override
  String get remoteDshPort => '원격 DSH 포트';

  @override
  String get remoteDshToken => 'DSH 로그인 토큰';

  @override
  String get remoteDshTokenHelp => '기존 인스턴스의 실행 URL에 포함된 토큰을 입력하세요. 이 휴대폰의 보안 저장소에만 저장돼요.';

  @override
  String get remoteAttachWorkingDirectoryHelp =>
      '기존 인스턴스에서는 디렉터리를 자동으로 탐색하지 않아요. 원격 절대 경로를 입력하거나, 비워 두면 DSH 기본 디렉터리를 사용해요.';

  @override
  String get remoteSshCompression => 'SSH 압축';

  @override
  String get remoteSshCompressionHelp => '기본으로 켜져 있어요. 인증 후 압축을 협상하며, 서버가 지원하지 않으면 자동으로 비압축으로 전환해요.';

  @override
  String get remoteRestartManaged => '관리형 DSH 재시작';

  @override
  String get remoteRestartManagedWarning =>
      '앱에 기록된 원격 DSH를 중지하고 다시 시작해요. 다른 클라이언트와 진행 중인 대화가 중단될 수 있어요.\n\n다른 사용자가 사용 중이 아닌지 확인한 뒤 계속하세요. 일반 연결 테스트에서는 이 작업이 실행되지 않아요.';

  @override
  String get remoteErrSharedInstance =>
      '원격 관리형 DSH가 아직 실행 중이지만 시작 명령이 다르거나 시작 로그가 없어요.\n\n공유 인스턴스를 보호하기 위해 자동으로 재시작하지 않았어요. 설정을 확인하거나 \'연결만\'으로 전환하거나, \'호스트 편집\'에서 \'관리형 DSH 재시작\'을 직접 선택하세요.';

  @override
  String get remoteErrAttachSettings => '유효한 원격 DSH 포트와 로그인 토큰을 입력하세요';

  @override
  String get remoteDshAttached => '기존 DSH에 연결됨';

  @override
  String get remoteConnectionSettings => '연결 설정';

  @override
  String get remoteAutoConnectOnStartup => '마지막으로 사용한 호스트에 연결';

  @override
  String get remoteAutoConnectOnStartupHint => '끄면 이 휴대폰에서 시작해요';

  @override
  String get remoteStepConnect => '서버 연결';

  @override
  String get remoteStepVerifyHostKey => '호스트 지문 확인';

  @override
  String get remoteStepStartDsh => 'DSH 시작';

  @override
  String get remoteStepTunnel => '터널 생성';

  @override
  String get remoteConnecting => '연결 중';

  @override
  String get remoteConnected => '연결됨';

  @override
  String get remoteReconnecting => '다시 연결 중';

  @override
  String remoteReconnectAttempt(int count) {
    return '다시 연결 중 · $count번째 시도';
  }

  @override
  String get remoteErrInvalidServer => '서버 주소가 올바르지 않아요';

  @override
  String get remoteErrEmailPassword => '이메일 또는 비밀번호가 올바르지 않아요';

  @override
  String get remoteErrHostNotInAccount => '계정에서 이 호스트를 찾을 수 없어요';

  @override
  String get remoteHostFallback => '이 호스트';

  @override
  String get remoteErrHostOffline => '호스트가 현재 오프라인이에요';

  @override
  String remoteErrHostRemoved(String name) {
    return '\'$name\' 호스트가 더 이상 DSH Remote 계정에 없어요';
  }

  @override
  String get remoteErrRelaySignInExpired => 'DSH Remote 로그인이 만료되었어요';

  @override
  String get remoteErrIdentityKeyChanged => '호스트 신원 키가 이전과 달라요';

  @override
  String get remoteErrIdentityUnconfirmed => '호스트 신원 지문이 아직 확인되지 않았어요';

  @override
  String get remoteErrConnectionReplaced => '원격 연결이 다른 연결로 대체되었어요';

  @override
  String get remoteErrHostRejected => '호스트가 연결을 거부했어요';

  @override
  String get remoteErrHostNotOwned => '이 호스트는 DSH Remote 계정에 속해 있지 않아요';

  @override
  String get remoteErrUpdateNeeded => '버전이 일치하지 않아요. DSH Go와 호스트의 원격 플러그인을 업데이트하세요';

  @override
  String get remoteErrVersionIncompatible => '호스트의 DSH 또는 원격 플러그인을 업데이트해야 해요';

  @override
  String get remoteErrSignInTimeout => '로그인 시간이 초과되었어요';

  @override
  String get remoteSignInCancelled => '로그인이 취소되었어요';

  @override
  String get remoteErrBrowserSignInUnsupported => '서버가 브라우저 로그인을 지원하지 않아요';

  @override
  String get remoteErrTooManyRequests => '요청이 너무 많아요';

  @override
  String get remoteErrHostUnreachable => '원격 호스트에 연결할 수 없어요';

  @override
  String get remoteErrRemoteConnection => '원격 연결에 실패했어요';

  @override
  String get remoteOnline => '온라인';

  @override
  String get remoteOffline => '오프라인';

  @override
  String get remoteUnavailable => '사용 불가';

  @override
  String get remoteErrHostNotFound => '이 호스트를 찾을 수 없어요';

  @override
  String get remoteConnectionStopped => '원격 연결이 중지되었어요';

  @override
  String remoteBootstrapReusePort(int port) {
    return '이미 실행 중인 DSH 재사용 (포트 $port)';
  }

  @override
  String get remoteBootstrapStarting => '원격 DSH 시작 중…';

  @override
  String remoteErrCommandNotFound(String command) {
    return '원격 호스트에서 \'$command\' 명령을 찾을 수 없어요';
  }

  @override
  String get remoteErrDshMissing => '이 호스트에 dsh가 설치되어 있지 않아요. 먼저 설치하거나 시작 명령에 전체 경로를 입력하세요.';

  @override
  String get remoteStartCommandExample => '시작 명령 예시: ~/.nvm/versions/node/v22.0.0/bin/dsh web';

  @override
  String get remoteErrDshStartTimeout => '원격 DSH 시작 시간이 초과되었어요';

  @override
  String get remoteErrDshExited => '원격 DSH가 시작 직후 종료되었어요';

  @override
  String get remoteErrDshStart => '원격에서 DSH를 시작하지 못했어요';

  @override
  String remoteExitCode(int code) {
    return '종료 코드 $code';
  }

  @override
  String get remoteErrNoShell => '호스트에 사용 가능한 sh가 없어요. Windows 호스트에는 먼저 Git for Windows를 설치해야 해요.';

  @override
  String get remoteErrFingerprintChanged => '호스트 지문이 이전과 달라 연결을 끊었어요';

  @override
  String get remoteErrFingerprintUnconfirmed => '호스트 지문이 아직 확인되지 않았어요';

  @override
  String get remoteHostTrustCancelled => '호스트 신뢰가 취소되었어요';

  @override
  String get remoteCheckingDsh => '원격 DSH 확인 중…';

  @override
  String get remoteErrDshPort => '원격 DSH 포트에 연결할 수 없어요';

  @override
  String get remoteDshReused => '원격에서 이미 실행 중인 DSH를 재사용했어요';

  @override
  String get remoteDshStarted => '원격에서 DSH를 시작했어요';

  @override
  String get remoteErrDshTokenRejected =>
      '원격 DSH가 로그인 토큰을 거부해 자동 재시작하지 않았어요. 토큰을 확인하거나 \'호스트 편집\'에서 관리형 인스턴스를 직접 재시작하세요.';

  @override
  String get remoteErrDshSignIn => '원격 DSH에 로그인하지 못했어요';

  @override
  String get remoteErrDshTunnel => '터널을 통해 DSH에 연결하지 못했어요';

  @override
  String get remoteErrDshSignInExpired => '원격 DSH 로그인이 만료되었어요';

  @override
  String get remoteErrDshStopped => '원격 DSH 실행이 중지되었어요';

  @override
  String get remoteErrSshDisconnected => 'SSH 연결이 끊어졌어요';

  @override
  String get remoteErrSshUnresponsive => 'SSH 연결에서 응답이 없어요';

  @override
  String remoteRetryCount(int count) {
    return '$count회 재시도함';
  }

  @override
  String get remoteErrSshNetworkChanged => '네트워크 변경으로 SSH 연결이 끊어졌어요';

  @override
  String get remoteErrReadFingerprint => '호스트 지문을 읽지 못했어요';

  @override
  String get remoteErrNoFingerprint => '서버가 호스트 지문을 제공하지 않았어요';

  @override
  String get remoteErrPasswordMissing => '비밀번호를 입력하세요';

  @override
  String remoteErrAddressUnresponsive(String host, int port) {
    return '$host:$port에서 응답이 없어요';
  }

  @override
  String get remoteErrPrivateKeyMissing => '개인 키를 입력하세요';

  @override
  String get remoteErrKeyNeedsPassword => '이 개인 키에는 암호가 필요해요';

  @override
  String get remoteErrKeyPassword => '개인 키 암호가 올바르지 않아요';

  @override
  String get remoteErrKeyUnreadable => '개인 키를 읽을 수 없어요';

  @override
  String remotePrivateKeyFormats(String error) {
    return 'OpenSSH 및 PEM 형식의 Ed25519, RSA, ECDSA 개인 키를 지원해요.\n$error';
  }

  @override
  String remoteErrAddressRejected(String address) {
    return '$address에서 연결을 거부했어요';
  }

  @override
  String remoteErrSshHostNotFound(String host) {
    return '\'$host\' 호스트를 찾을 수 없어요';
  }

  @override
  String remoteErrSshAddressUnresponsive(String address) {
    return '$address에서 응답이 없어요';
  }

  @override
  String get remoteErrUsernamePassword => '사용자 이름 또는 비밀번호가 올바르지 않아요';

  @override
  String get remoteErrPrivateKeyRejected => '서버가 이 개인 키를 허용하지 않아요';

  @override
  String remoteAuthorizedKeysHelp(String username, String error) {
    return '공개 키가 $username 계정의 ~/.ssh/authorized_keys에 추가되어 있는지 확인하세요.\n$error';
  }

  @override
  String get remoteErrFingerprintUntrusted => '호스트 지문이 신뢰되지 않았어요';

  @override
  String get remoteErrSshHandshakeTimeout => 'SSH 핸드셰이크 시간이 초과되었어요';

  @override
  String get remoteErrSshInterrupted => 'SSH 연결이 중단되었어요';

  @override
  String get remoteErrSshConnection => 'SSH 연결에 실패했어요';

  @override
  String get remoteErrCommandTimeout => '원격 명령 시간이 초과되었어요';

  @override
  String get remoteHostedErrNetwork => '공유 서비스에 연결할 수 없어요. 네트워크를 확인한 뒤 다시 시도하세요.';

  @override
  String get remoteHostedErrTooLarge => '대화가 너무 커서 링크를 생성할 수 없어요';

  @override
  String get remoteHostedErrRateLimited => '공유 요청이 너무 잦아요. 잠시 후 다시 시도하세요.';

  @override
  String get remoteHostedErrCreate => '링크를 생성하지 못했어요';

  @override
  String get remoteHostedErrUnavailable => '공유 서비스를 일시적으로 사용할 수 없어요. 잠시 후 다시 시도하세요.';

  @override
  String get remoteHostedErrGone => '링크가 만료되었거나 삭제되었어요';

  @override
  String get remoteHostedErrForbidden => '이 링크를 삭제할 권한이 없어요';

  @override
  String get remoteHostedErrBroken => '링크가 불완전하거나 손상되었어요';

  @override
  String get remoteChat => '채팅';

  @override
  String get remoteHostedTtlWeek => '7일';

  @override
  String get remoteHostedTtlMonth => '30일';

  @override
  String get remoteHostedTtlForever => '영구';

  @override
  String get remoteForumSignIn => '포럼 로그인';

  @override
  String get remoteForumSignInBenefits => '글쓰기, 답글, 좋아요';

  @override
  String get remoteForumFinishSignIn => '브라우저에서 로그인을 완료하세요';

  @override
  String get remoteReopenBrowser => '브라우저 다시 열기';

  @override
  String get remoteForumSettings => '포럼 설정';

  @override
  String get remoteForumAccount => '포럼 계정';

  @override
  String get remoteForumTopic => '토픽';

  @override
  String get remoteForumLikesReceived => '받은 좋아요';

  @override
  String get remoteForumDaysVisited => '방문 일수';

  @override
  String get remoteForumNotifications => '알림';

  @override
  String remoteForumUnreadCount(int count) {
    return '읽지 않음 $count개';
  }

  @override
  String get remoteForumErrAddress => '주소가 올바르지 않아요';

  @override
  String get remoteForumAddress => '포럼 주소';

  @override
  String remoteForumDefaultAddress(String host) {
    return '기본값: $host';
  }

  @override
  String get remoteRestoreDefault => '기본값 복원';

  @override
  String get remoteForumUploadingImage => '이미지 업로드 중…';

  @override
  String get remoteForumErrUploadImage => '이미지를 업로드하지 못했어요';

  @override
  String get remoteForumTitleRequired => '먼저 제목을 입력하세요';

  @override
  String get remoteForumCategoryRequired => '카테고리를 선택하세요';

  @override
  String get remoteForumBodyRequired => '내용을 입력한 뒤 게시하세요';

  @override
  String remoteForumReplyCaption(String username, String title) {
    return '@$username에게 답글 · $title';
  }

  @override
  String get remoteForumNewTopic => '새 토픽';

  @override
  String get remoteForumTitle => '제목';

  @override
  String get remoteForumComposerHint => '내용을 입력하세요. Markdown을 지원해요.';

  @override
  String get remoteForumPublish => '게시';

  @override
  String get remoteForumImage => '이미지';

  @override
  String get remoteForumAttachShareCode => '공유 코드 첨부';

  @override
  String get remoteForumPendingApproval => '제출되었어요. 승인 후 표시돼요.';

  @override
  String get remoteForumLatest => '최신';

  @override
  String get remoteForumTop => '인기';

  @override
  String get remoteForumErrOpen => '포럼을 열지 못했어요';

  @override
  String get remoteForumNoTopics => '아직 토픽이 없어요';

  @override
  String get remoteForumPost => '글쓰기';

  @override
  String get remoteForum => '포럼';

  @override
  String remoteForumNotificationsUnread(int count) {
    return '알림, 읽지 않음 $count개';
  }

  @override
  String get remoteForumSearch => '검색';

  @override
  String get remoteForumSearchHint => '토픽 및 게시글 검색';

  @override
  String get remoteForumSignedIn => '포럼에 로그인됨';

  @override
  String get remoteForumSignInForNotifications => '로그인 후 알림을 확인하세요';

  @override
  String get remoteForumErrNotifications => '알림을 불러오지 못했어요';

  @override
  String get remoteForumNoNotifications => '아직 알림이 없어요';

  @override
  String get remoteForumMarkAllRead => '모두 읽음';

  @override
  String get remoteForumSomeone => '다른 사용자';

  @override
  String remoteForumNotificationMention(String who) {
    return '$who님이 회원님을 언급했어요';
  }

  @override
  String remoteForumNotificationGroupMention(String who) {
    return '$who님이 회원님의 그룹을 언급했어요';
  }

  @override
  String remoteForumNotificationReply(String who) {
    return '$who님이 답글을 남겼어요';
  }

  @override
  String remoteForumNotificationQuote(String who) {
    return '$who님이 회원님의 글을 인용했어요';
  }

  @override
  String remoteForumNotificationEdit(String who) {
    return '$who님이 내 게시글을 수정했어요';
  }

  @override
  String remoteForumNotificationLikes(String who, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$who님 등 $count명이 내 게시글에 좋아요를 눌렀어요',
      one: '$who님이 내 게시글에 좋아요를 눌렀어요',
    );
    return '$_temp0';
  }

  @override
  String remoteForumNotificationLike(String who) {
    return '$who님이 내 게시글에 좋아요를 눌렀어요';
  }

  @override
  String remoteForumNotificationLikedPosts(String who, int count) {
    return '$who님이 내 게시글 $count개에 좋아요를 눌렀어요';
  }

  @override
  String remoteForumNotificationReaction(String who) {
    return '$who님이 내 게시글에 반응했어요';
  }

  @override
  String remoteForumNotificationMessage(String who) {
    return '$who님이 개인 메시지를 보냈어요';
  }

  @override
  String remoteForumNotificationMessageInvite(String who) {
    return '$who님이 개인 메시지에 초대했어요';
  }

  @override
  String remoteForumNotificationTopicInvite(String who) {
    return '$who님이 토픽에 초대했어요';
  }

  @override
  String remoteForumNotificationNewReply(String who) {
    return '$who님이 새 답글을 작성했어요';
  }

  @override
  String remoteForumNotificationNewTopic(String who) {
    return '$who님이 새 토픽을 작성했어요';
  }

  @override
  String remoteForumNotificationLink(String who) {
    return '$who님이 내 게시글을 링크했어요';
  }

  @override
  String remoteForumNotificationBadge(String badge) {
    return '\'$badge\' 배지를 획득했어요';
  }

  @override
  String remoteForumNotificationMoved(String who) {
    return '$who님이 내 게시글을 이동했어요';
  }

  @override
  String get remoteForumBookmarkReminder => '북마크 알림';

  @override
  String get remoteForumTopicReminder => '토픽 알림';

  @override
  String get remoteForumPostApproved => '게시글이 승인되었어요';

  @override
  String get remoteForumAdminProblems => '포럼에 처리해야 할 문제가 있어요';

  @override
  String get remoteForumNewNotification => '새 알림';

  @override
  String get remoteForumUnread => '읽지 않음';

  @override
  String get remoteForumErrShareCode => '공유 코드를 열지 못했어요';

  @override
  String get remoteForumPoll => '투표';

  @override
  String get remoteForumVideo => '동영상';

  @override
  String get remoteForumEmbed => '임베드 콘텐츠';

  @override
  String get remoteForumVoteOnWeb => '웹에서 투표하기';

  @override
  String get remoteForumErrSearch => '검색하지 못했어요';

  @override
  String remoteForumNoSearchResults(String term) {
    return '\'$term\'에 대한 검색 결과가 없어요';
  }

  @override
  String get remoteForumBookmarkRemoved => '북마크를 해제했어요';

  @override
  String get remoteForumBookmarkAdded => '북마크에 추가했어요';

  @override
  String get remoteLinkCopied => '링크를 복사했어요';

  @override
  String get remoteForumErrTopic => '이 토픽을 열지 못했어요';

  @override
  String get remoteForumTopicClosed => '토픽이 닫혔어요';

  @override
  String get remoteForumReplyHint => '답글 작성…';

  @override
  String get remoteForumSignInToReply => '로그인 후 답글 작성';

  @override
  String remoteForumReplyTo(String username) {
    return '@$username에게 답글';
  }

  @override
  String get remoteForumPostDeleted => '게시글이 삭제되었어요';

  @override
  String get remoteForumPostHidden => '게시글이 숨겨졌어요';

  @override
  String get remoteForumUnlike => '좋아요 취소';

  @override
  String get remoteForumLike => '좋아요';

  @override
  String get remoteForumRemoveBookmark => '북마크 해제';

  @override
  String get remoteForumBookmark => '북마크';

  @override
  String get remoteForumActionPinned => '토픽을 고정했어요';

  @override
  String get remoteForumActionUnpinned => '고정을 해제했어요';

  @override
  String get remoteForumActionClosed => '토픽을 닫았어요';

  @override
  String get remoteForumActionReopened => '토픽을 다시 열었어요';

  @override
  String get remoteForumActionAutoClosed => '토픽이 자동으로 닫혔어요';

  @override
  String get remoteForumActionAutoOpened => '토픽이 자동으로 열렸어요';

  @override
  String get remoteForumActionArchived => '토픽을 보관했어요';

  @override
  String get remoteForumActionUnarchived => '보관을 해제했어요';

  @override
  String get remoteForumActionListed => '토픽을 공개했어요';

  @override
  String get remoteForumActionUnlisted => '토픽을 비공개로 전환했어요';

  @override
  String get remoteForumActionSplit => '토픽을 분리했어요';

  @override
  String get remoteForumActionBanner => '배너로 설정했어요';

  @override
  String get remoteForumActionRemoveBanner => '배너를 해제했어요';

  @override
  String get remoteForumActionUpdated => '토픽을 업데이트했어요';

  @override
  String get remoteLoading => '불러오는 중';

  @override
  String get remoteForumJustNow => '방금';

  @override
  String remoteForumMinutesAgo(int count) {
    return '$count분 전';
  }

  @override
  String remoteForumHoursAgo(int count) {
    return '$count시간 전';
  }

  @override
  String remoteForumDaysAgo(int count) {
    return '$count일 전';
  }

  @override
  String remoteForumReplyCount(int count) {
    return '답글 $count개';
  }

  @override
  String remoteForumNewReplyCount(int count) {
    return '새 답글 $count개';
  }

  @override
  String get remoteForumNew => '새 글';

  @override
  String remoteForumErrorRetry(String error) {
    return '$error · 다시 시도';
  }

  @override
  String get remoteForumNoMore => '더 이상 없어요';

  @override
  String get remoteHostKeyTrustTitle => '이 호스트를 신뢰할까요?';

  @override
  String remoteHostKeyFirstConnection(String name, String address) {
    return '\'$name\' ($address)에 처음 연결해요. 본인 호스트가 맞는지 지문을 확인하세요.';
  }

  @override
  String get remoteHostKeyTrustConnect => '신뢰하고 연결';

  @override
  String get remoteHostKeyChangedTitle => '신원 지문이 변경되었어요';

  @override
  String remoteRelayKeyChangedBody(String name) {
    return '\'$name\' 호스트의 신원 키가 변경되었어요.\n\n호스트의 원격 플러그인을 재설치한 경우에만 계속하세요. 그렇지 않다면 사칭 위험이 있어요.';
  }

  @override
  String remoteRelayKeyFirstBody(String name) {
    return '\'$name\'에 처음 연결해요. 호스트의 원격 플러그인에 표시된 지문과 일치하는지 확인한 뒤 계속하세요.';
  }

  @override
  String get remoteHostKeyChangeWarning => '이후 지문이 바뀌면 앱에서 연결을 거부해요.';

  @override
  String get remoteHostKeyTrustAgain => '다시 신뢰';

  @override
  String get remoteHostKeyReading => '호스트 지문 읽는 중…';

  @override
  String remoteHostSwitcherSemantics(String name, String status) {
    return '현재 호스트: $name, $status. 호스트 전환';
  }

  @override
  String get remoteSwitchHost => '호스트 전환';

  @override
  String get remoteThisPhoneDsh => '이 휴대폰의 DSH';

  @override
  String get remoteRemoteLabel => '원격';

  @override
  String remoteRemotePlatform(String platform) {
    return '원격 · $platform';
  }

  @override
  String get remoteConnectComputer => '컴퓨터 또는 서버 연결';

  @override
  String get remoteManageHosts => '원격 호스트 관리';

  @override
  String get remoteConnectionMethods => 'SSH 또는 DSH Remote로 연결';

  @override
  String get remoteRelayLoginRequired => '서버 주소, 이메일, 비밀번호를 입력하세요';

  @override
  String get remoteErrSignIn => '로그인하지 못했어요';

  @override
  String get remoteSelfHostedServer => '자체 호스팅 서버';

  @override
  String get remoteSelfHostedSignInHelp => '서버 주소를 입력하면 이메일과 비밀번호로 바로 로그인하거나, 해당 서버로 먼저 전환한 뒤 다른 로그인 방식을 선택할 수 있어요.';

  @override
  String get remoteUseServer => '이 서버 사용';

  @override
  String get remoteServerAddress => '서버 주소';

  @override
  String get remoteEmail => '이메일';

  @override
  String get remotePassword => '비밀번호';

  @override
  String get remoteRestoreServer => '기본 서버 dsh.r2049.cn 복원';

  @override
  String get remoteConsole => '원격 콘솔';

  @override
  String get remoteHostsIntro => '컴퓨터나 서버의 DSH를 휴대폰에서 이어서 사용하세요';

  @override
  String get remoteSshHosts => 'SSH 호스트';

  @override
  String get remoteSshRequirements => '호스트에 SSH만 켜져 있으면 돼요 — 에이전트 전용(DSH 불필요) 또는 전체 DSH 지원';

  @override
  String get remoteAddSshHost => 'SSH 호스트 추가';

  @override
  String get remoteSshDirect => '타사 서버를 거치지 않아요';

  @override
  String get remoteWebConsole => '웹 원격 콘솔';

  @override
  String get remoteWebConsoleProvider => 'dsh.r2049.cn · 타사 페이지';

  @override
  String remoteActiveHost(String name) {
    return '\'$name\' 사용 중';
  }

  @override
  String get remoteSwitchToPhone => '이 휴대폰으로 전환';

  @override
  String get remoteSignInAgain => '다시 로그인';

  @override
  String get remoteHostSettings => '호스트 설정';

  @override
  String get remoteReconnect => '다시 연결';

  @override
  String get remoteReconnectingEllipsis => '다시 연결 중…';

  @override
  String remoteReconnectReason(String reason) {
    return '다시 연결 중 · $reason';
  }

  @override
  String get remoteConnectedEncrypted => '연결됨 · 종단간 암호화';

  @override
  String remoteConnectedVia(String path) {
    return '연결됨 · $path · 종단간 암호화';
  }

  @override
  String get remotePathDirect => '직접 연결';

  @override
  String get remotePathTurn => 'TURN';

  @override
  String get remotePathRelay => '릴레이';

  @override
  String remoteConnectedSsh(String address) {
    return '연결됨 · SSH $address';
  }

  @override
  String get remoteErrRefreshHosts => '호스트 목록을 새로고침하지 못했어요';

  @override
  String remoteHostOfflineHint(String name) {
    return '\'$name\' 호스트가 오프라인이에요. 컴퓨터에서 DSH를 시작한 뒤 다시 시도하세요.';
  }

  @override
  String get remoteRefreshHosts => '호스트 목록 새로고침';

  @override
  String get remoteSignOut => '로그아웃';

  @override
  String get remoteErrHostsRetry => '호스트 목록을 불러오지 못했어요 · 탭하여 다시 시도';

  @override
  String get remoteNoHosts => '아직 호스트가 없어요';

  @override
  String get remoteRelaySetupHelp => '호스트의 DSH에 원격 플러그인을 설치하고 로그인하세요';

  @override
  String get remoteRelaySignOutTitle => 'DSH Remote에서 로그아웃할까요?';

  @override
  String get remoteRelaySignOutBody => '계정에서 이 휴대폰이 제거돼요. 호스트의 DSH와 대화에는 영향이 없으며 언제든 다시 로그인할 수 있어요.';

  @override
  String get remoteRelaySignInTitle => 'DSH Remote 로그인';

  @override
  String get remoteRelaySignInHelp => 'DSH Remote 계정으로 여러 컴퓨터를 다른 네트워크에서 동기화해요 (선택)';

  @override
  String get remoteBrowserSignIn => '브라우저에서 로그인';

  @override
  String remoteSignInWithProvider(String provider) {
    return '$provider 계정으로 로그인';
  }

  @override
  String get remoteComingSoon => '지원 예정';

  @override
  String get remoteSelfHostedEmailSignIn => '자체 호스팅 서버 · 이메일 로그인';

  @override
  String get remoteBrowserSignInPending => '브라우저에서 로그인을 완료하세요…';

  @override
  String get remoteCopySignInLink => '로그인 링크 복사';

  @override
  String get remoteSshAddressRequired => '호스트 주소(IP 또는 도메인)를 입력하세요';

  @override
  String get remoteSshUsernameRequired => '로그인 사용자 이름을 입력하세요';

  @override
  String get remoteSshPasswordRequired => 'SSH 비밀번호를 입력하거나 개인 키를 사용하세요';

  @override
  String get remoteSshKeyRequired => '개인 키 전체(-----BEGIN으로 시작)를 붙여넣으세요';

  @override
  String get remoteHostKeyResetTitle => '호스트 지문을 초기화할까요?';

  @override
  String get remoteHostKeyResetBody => '호스트를 재설치하거나 교체한 경우에만 사용하세요. 다음 연결 시 지문을 다시 확인해요.';

  @override
  String get remoteReset => '초기화';

  @override
  String remoteDeleteHostTitle(String name) {
    return '\'$name\' 호스트를 삭제할까요?';
  }

  @override
  String get remoteDeleteHostBody => '이 휴대폰에 저장된 호스트 설정, 비밀번호, 개인 키가 삭제돼요. 호스트의 DSH와 대화에는 영향이 없어요.';

  @override
  String remoteErrReadKey(String error) {
    return '읽지 못했어요: $error';
  }

  @override
  String get remoteErrPublicKeyFile => '개인 키 파일이 아니에요. .pub가 없는 파일(예: id_ed25519)을 선택하세요.';

  @override
  String get remotePrivateKeyImported => '개인 키를 가져왔어요. 원본 파일은 삭제해도 돼요.';

  @override
  String get remoteEditHost => '호스트 편집';

  @override
  String get remoteSshHostIntro => '컴퓨터나 서버의 DSH에 연결하세요';

  @override
  String get remoteHostBasicInfo => '기본 정보';

  @override
  String get remoteHostNameHint => '예: 내 컴퓨터, 집 Mac';

  @override
  String get remoteHost => '호스트';

  @override
  String get remoteHostAddressHint => '192.168.1.20 또는 example.com';

  @override
  String get remoteUsername => '사용자 이름';

  @override
  String get remotePort => '포트';

  @override
  String get remoteAuthentication => '로그인 방식';

  @override
  String get remotePasswordStorageHelp => '이 휴대폰에만 저장되며 Android Keystore로 암호화돼요';

  @override
  String get remoteKeyStorageHelp => '이 휴대폰에만 저장되며 Android Keystore로 암호화돼요. Ed25519, RSA, ECDSA를 지원해요.';

  @override
  String get remotePasswordStorageHelpIos => '이 휴대폰에만 저장되며 시스템 키체인으로 암호화돼요';

  @override
  String get remoteKeyStorageHelpIos => '이 휴대폰에만 저장되며 시스템 키체인으로 암호화돼요. Ed25519, RSA, ECDSA를 지원해요.';

  @override
  String get remotePrivateKey => '개인 키';

  @override
  String get remotePrivateKeySavedKeep => '개인 키가 저장되어 있어요 (비워 두면 유지)';

  @override
  String get remotePasswordSavedKeep => '비밀번호가 저장되어 있어요 (비워 두면 유지)';

  @override
  String get remotePassphraseSavedKeep => '개인 키 암호가 저장되어 있어요 (비워 두면 유지)';

  @override
  String get remoteAttachTokenSavedKeep => '로그인 토큰이 저장되어 있어요 (비워 두면 유지)';

  @override
  String get remoteShow => '표시';

  @override
  String get remoteImportKeyFile => '파일에서 가져오기';

  @override
  String get remotePrivateKeyPassword => '개인 키 암호 (선택)';

  @override
  String get remoteStartCommand => '시작 명령';

  @override
  String get remoteStartCommandHelp => 'nvm으로 설치한 경우 전체 경로를 입력할 수 있어요';

  @override
  String get remoteWorkingDirectory => '작업 디렉터리 (선택)';

  @override
  String get remoteWorkingDirectoryHelp => '새 채팅의 기본 폴더예요. ~/를 지원해요.';

  @override
  String get remoteHostFingerprint => '호스트 지문';

  @override
  String get remoteHostKeyNotConfirmed => '아직 확인되지 않음';

  @override
  String get remoteHostKeyFirstCheck => '처음 연결할 때 지문 확인을 요청해요';

  @override
  String get remoteDeleteHost => '이 호스트 삭제';

  @override
  String get remoteTesting => '테스트 중';

  @override
  String get remoteTestConnection => '연결 테스트';

  @override
  String get remoteHostedUpdateRequired => '이 링크를 열려면 앱을 업데이트하세요';

  @override
  String get remoteHostedCannotOpen => '이 링크를 열 수 없어요';

  @override
  String get remoteOpening => '여는 중…';

  @override
  String get remoteHostedNeverExpires => '영구 유효';

  @override
  String get remoteHostedExpired => '만료됨';

  @override
  String get remoteHostedExpiresToday => '오늘 만료';

  @override
  String get remoteHostedExpiresTomorrow => '내일 만료';

  @override
  String remoteHostedExpiresOn(String date) {
    return '$date 만료';
  }

  @override
  String get remoteHostedDeleteTitle => '이 링크를 삭제할까요?';

  @override
  String remoteHostedDeleteBody(String title) {
    return '\'$title\'의 공유 링크가 즉시 만료돼요';
  }

  @override
  String get remoteHostedLinkDeleted => '링크를 삭제했어요';

  @override
  String get remoteUndo => '실행 취소';

  @override
  String get remoteHostedMyLinks => '내 공유 링크';

  @override
  String get remoteHostedNoLinks => '아직 공유 링크가 없어요';

  @override
  String get remoteHostedErrDeleteNetwork => '삭제하지 못했어요. 네트워크를 확인한 뒤 다시 시도하세요.';

  @override
  String get remoteHostedErrDelete => '삭제하지 못했어요. 잠시 후 다시 시도하세요.';

  @override
  String get remoteDirectoryPickerTitle => '폴더 선택';

  @override
  String get remoteDirectoryChoose => '선택';

  @override
  String get remoteDirectoryDefault => '기본 작업 디렉터리';

  @override
  String get remoteDirectoryHome => '홈';

  @override
  String get remoteDirectoryPhoneStorage => '휴대폰 저장소';

  @override
  String get remoteDirectoryDownloads => '다운로드';

  @override
  String get remoteDirectoryDownloadsPath => '휴대폰 저장소/Download';

  @override
  String get remoteDirectoryDocuments => '문서';

  @override
  String get remoteDirectoryDocumentsPath => '휴대폰 저장소/Documents';

  @override
  String get remoteDirectoryLocations => '위치';

  @override
  String get remoteDirectoryRecent => '최근';

  @override
  String get remoteDirectoryEnterPath => '경로 입력';

  @override
  String get remoteDirectoryGo => '이동';

  @override
  String get remoteDirectoryAbsolutePath => '/root/workspace 또는 C:/Users/me 같은 전체 경로를 입력하세요';

  @override
  String get remoteDirectoryNewFolder => '새 폴더';

  @override
  String remoteDirectoryParentCaption(String name) {
    return '위치: \'$name\'';
  }

  @override
  String get remoteDirectoryFolderName => '폴더 이름';

  @override
  String get remoteDirectoryRoot => '루트';

  @override
  String get remoteDirectoryErrCreate => '폴더를 만들지 못했어요';

  @override
  String get remoteDirectoryNoSubfolders => '하위 폴더가 없어요';

  @override
  String get remoteDirectoryHideHidden => '숨김 폴더 접기';

  @override
  String remoteDirectoryShowHidden(int count) {
    return '숨김 폴더 $count개 표시';
  }

  @override
  String get remoteDirectoryTruncated => '폴더가 너무 많아 앞부분만 표시해요';

  @override
  String get remoteWorkspaceAdd => '워크스페이스 추가';

  @override
  String remoteWorkspaceAdded(String name) {
    return '\'$name\' 워크스페이스를 추가했어요';
  }

  @override
  String get remoteWorkspaceErrAdd => '워크스페이스를 추가하지 못했어요';

  @override
  String get remoteWorkspaceNoChats => '채팅 없음';

  @override
  String remoteWorkspaceChatCount(int count) {
    return '채팅 $count개';
  }

  @override
  String get remoteWorkspaceErrRename => '이름을 변경하지 못했어요';

  @override
  String remoteWorkspaceRemoved(String name) {
    return '\'$name\' 워크스페이스를 제거했어요';
  }

  @override
  String get remoteWorkspaceErrRemove => '워크스페이스를 제거하지 못했어요';

  @override
  String get remoteWorkspaceRename => '워크스페이스 이름 변경';

  @override
  String get remoteWorkspaceName => '워크스페이스 이름';

  @override
  String get remoteWorkspaceNameRequired => '이름을 입력하세요';

  @override
  String remoteWorkspaceRemoveTitle(String name) {
    return '\'$name\' 워크스페이스를 제거할까요?';
  }

  @override
  String get remoteWorkspaceRemoveBody => '폴더와 채팅은 그대로 유지돼요';

  @override
  String get remoteWorkspaceRemove => '제거';

  @override
  String get remoteWorkspace => '워크스페이스';

  @override
  String get remoteWorkspaceNewChatHere => '여기서 새 채팅';

  @override
  String get remoteWorkspaceUnpin => '고정 해제';

  @override
  String get remoteWorkspaceGroup => '그룹';

  @override
  String get remoteWorkspaceUngrouped => '미분류';

  @override
  String get remoteWorkspaceRemoveAction => '워크스페이스 제거';

  @override
  String get remoteWorkspaceNewGroup => '새 그룹';

  @override
  String get remoteWorkspaceGroupName => '그룹 이름';

  @override
  String remoteDirectoryPhonePath(String path) {
    return '휴대폰 저장소/$path';
  }

  @override
  String get remoteDirectoryInvalidName => '이름에는 \'/\'를 넣을 수 없어요';

  @override
  String get remoteWorkspaceErrNameConflict => '같은 이름의 워크스페이스가 이미 있어요';

  @override
  String get remoteWorkspaceErrInvalidPath => '이 폴더는 워크스페이스로 사용할 수 없어요';

  @override
  String get remoteWorkspaceErrNotFound => '이 워크스페이스는 더 이상 존재하지 않아요';

  @override
  String get remoteDirectoryErrUnreadable => '이 폴더를 열 수 없어요';

  @override
  String get remoteDirectoryErrExists => '같은 이름의 폴더가 이미 있어요';

  @override
  String get remoteDirectoryErrUnavailable => '이 호스트에서는 여기서 폴더를 탐색할 수 없어요';

  @override
  String get remoteDirectorySystemPicker => '시스템 창에서 선택';

  @override
  String get remoteWorkspaceErrUnsupported => '이 호스트는 이 작업을 지원하지 않아요';

  @override
  String get remoteWorkspaceAllChats => '모든 채팅';

  @override
  String remoteWorkspaceSwitcherSemantics(String name) {
    return '워크스페이스: $name. 워크스페이스 전환';
  }

  @override
  String get remoteWorkspaceManage => '워크스페이스 관리';

  @override
  String get remoteWorkspaceErrLoad => '워크스페이스를 불러오지 못했어요';

  @override
  String get remoteWorkspaceEmpty => '아직 워크스페이스가 없어요';

  @override
  String get remoteWorkspaceEmptyHint => '자주 쓰는 폴더를 추가해 보세요';

  @override
  String remoteWorkspaceCount(int count) {
    return '워크스페이스 $count개';
  }

  @override
  String remoteDirectoryConfirmFolder(String action, String name) {
    return '\'$name\' $action';
  }

  @override
  String remoteHostKeyMismatchDetail(String saved, String received, String type) {
    return '호스트를 재설치하거나 교체했다면 호스트 설정에서 지문을 초기화하세요.\n저장된 값: $saved\n수신된 값: $received ($type)';
  }

  @override
  String remoteForumCompactReplies(int count, String label) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '답글 $label');
    return '$_temp0';
  }

  @override
  String remoteForumCompactViews(int count, String label) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '조회 $label');
    return '$_temp0';
  }

  @override
  String remoteForumYearDate(int year, String month, int day) {
    return '$year년 $month월 $day일';
  }

  @override
  String remoteHostedMonthDate(String month, int day) {
    return '$month월 $day일';
  }

  @override
  String remoteHostedYearDate(int year, String month, int day) {
    return '$year년 $month월 $day일';
  }

  @override
  String remoteForumTenThousands(String value) {
    return '$value만';
  }

  @override
  String get remoteForumSemanticsSeparator => ', ';

  @override
  String remoteHostKeyVerifyCommand(String command) {
    return '호스트에서 $command 명령을 실행하면 동일한 지문을 확인할 수 있어요. 이후 지문이 바뀌면 앱에서 연결을 거부해요.';
  }

  @override
  String remoteSshInstallCommand(String command) {
    return '아직 DSH가 설치되어 있지 않나요? 호스트에서 $command 명령을 실행하세요.';
  }

  @override
  String remoteRelayProvider(String project) {
    return '서비스 제공: $project';
  }

  @override
  String remoteRelayProviderServer(String project, String server) {
    return '서비스 제공: $project · 현재 서버: $server';
  }

  @override
  String remoteQuotedHostName(String name) {
    return '\'$name\'';
  }

  @override
  String remoteErrorDetail(String message, String detail) {
    return '$message ($detail)';
  }

  @override
  String get remotePathLan => 'LAN';

  @override
  String get remotePathP2p => 'P2P';

  @override
  String get remoteNetworkDetails => '네트워크 상세';

  @override
  String get remoteNetworkAutomatic => 'LAN → P2P → TURN → 릴레이 순서로 자동 시도하며, 모든 연결은 종단간 암호화돼요.';

  @override
  String get remoteNetworkCurrentPath => '현재 경로';

  @override
  String get remoteNetworkConnectDuration => '연결 소요 시간';

  @override
  String get remoteNetworkRoundTripTime => '왕복 지연 시간 (RTT)';

  @override
  String get remoteNetworkUnmeasured => '미측정';

  @override
  String get remoteNetworkUnknownPath => '아직 확인되지 않음';

  @override
  String remoteNetworkMilliseconds(int value) {
    return '$value ms';
  }

  @override
  String get remoteNetworkMeasure => '네트워크 새로고침 / 지연 시간 측정';

  @override
  String get remoteNetworkMeasuring => '측정 중…';

  @override
  String get remoteNetworkMeasureFailed => '지연 시간을 측정할 수 없어요. 잠시 후 다시 시도하세요.';

  @override
  String get remoteNetworkDisconnected => '연결이 끊어졌어요. 다시 연결한 뒤 측정하세요.';

  @override
  String get remoteNetworkFallback => '대체 경로 사유';

  @override
  String get remoteNetworkFallbackUnknown => '직접 연결에 실패해 사용 가능한 경로로 전환했어요.';

  @override
  String get remoteNetworkFallbackWebrtcUnavailable => '이 기기에서는 WebRTC를 사용할 수 없어 릴레이를 사용해요.';

  @override
  String get remoteNetworkFallbackDirectFailed => 'LAN / P2P 직접 연결에 실패해 대체 경로를 시도했어요.';

  @override
  String get remoteNetworkFallbackDirectTimeout => 'LAN / P2P 직접 연결 시간이 초과되어 대체 경로를 시도했어요.';

  @override
  String get remoteNetworkFallbackDirectRecentlyFailed => '최근 직접 연결에 실패해 우선 릴레이를 사용해요.';

  @override
  String get remoteNetworkFallbackTurnUnavailable => 'TURN을 사용할 수 없어 릴레이를 사용해요.';

  @override
  String get remoteNetworkFallbackTurnFailed => 'TURN 연결에 실패해 릴레이를 사용해요.';

  @override
  String get remoteNetworkFallbackTurnTimeout => 'TURN 연결 시간이 초과되어 릴레이를 사용해요.';

  @override
  String get remoteNetworkFallbackPathUnverified => 'WebRTC 경로 유형이 아직 확인되지 않았어요.';

  @override
  String get remoteNetworkSnapshotHint => '마지막으로 측정한 경로와 지연 시간을 표시해요. 새로고침하면 다시 측정해요.';

  @override
  String get remoteNetworkObservedAt => '마지막 측정';

  @override
  String get remoteHostedLoadFailed => '저장된 공유 링크를 불러오지 못했어요. 다시 시도하세요.';

  @override
  String get remoteHostedSaveFailed => '공유 링크 변경 사항을 저장하지 못했어요. 다시 시도하세요.';

  @override
  String get remoteHostedDeleteSaveFailed => '삭제가 저장되지 않아 링크가 아직 유효해요. 다시 시도하세요.';

  @override
  String get remoteHostedUndoUnsaved => '일단 삭제가 취소되었지만 실행 취소가 저장되지 않아 재시작 후 다시 삭제될 수 있어요. \'내 공유 링크\'에서 저장을 다시 시도하세요.';

  @override
  String get remoteHostedUndoFailed => '공유를 복구하지 못했어요. 삭제가 이미 시작되었을 수 있으니 \'내 공유 링크\'를 확인하세요.';

  @override
  String get remoteHostedCreatedUnsaved => '링크가 생성되어 공유할 수 있지만 기기에 저장되지 않았어요. 링크를 따로 보관한 뒤 \'내 공유 링크\'에서 저장을 다시 시도하세요.';

  @override
  String get remoteHostedStopFailed => '공유를 중단하지 못했어요. 링크가 아직 유효하니 다시 시도하세요.';

  @override
  String get remoteNetworkLocalIpVersion => '휴대폰 ICE IP 버전';

  @override
  String get remoteNetworkRemoteIpVersion => '호스트 ICE IP 버전';

  @override
  String get remoteNetworkIceProtocol => 'ICE 프로토콜';

  @override
  String get remoteCompactHistory => '기록 간소화';

  @override
  String get remoteErrHistoryModeChanged => '이 호스트는 더 이상 기록 간소화를 지원하지 않아요. 다른 호스트로 전환했다가 돌아오거나 앱을 재시작해 다시 불러오세요.';

  @override
  String get remoteCompactHistoryHint =>
      '이전 메시지의 도구 세부 정보를 줄이고, 실시간 응답과 승인은 그대로 유지해요.\n\n호스트를 전환하거나 앱을 재시작하면 적용되며, 구버전 호스트는 전체 기록을 계속 전송해요.';

  @override
  String get searchKwRemoteCompactHistory => '기록 간소화 히스토리 압축 경량 도구 전송 트래픽 대역폭 원격 compact slim lite';

  @override
  String get devicesTitle => '로그인된 기기';

  @override
  String get devicesHint => '이 호스트에 로그인한 휴대폰, 컴퓨터, 브라우저 목록이에요. 모르는 기기는 로그아웃할 수 있어요.';

  @override
  String get devicesEntryHint => '이 호스트에 연결된 기기를 확인하세요';

  @override
  String get devicesLoadFailed => '기기 목록을 불러오지 못했어요';

  @override
  String get devicesUnavailable => '이 호스트는 기기 목록을 제공하지 않아요';

  @override
  String get devicesThisDevice => '현재 기기';

  @override
  String get devicesOnline => '온라인';

  @override
  String devicesLastSignIn(String when) {
    return '$when 로그인';
  }

  @override
  String get devicesInsecure => '암호화 안 됨';

  @override
  String get devicesKindPhone => '휴대폰';

  @override
  String get devicesKindDesktop => '데스크톱 앱';

  @override
  String get devicesKindBrowser => '브라우저';

  @override
  String get devicesKindOther => '기타 기기';

  @override
  String get devicesSignOut => '로그아웃';

  @override
  String devicesSignOutTitle(String name) {
    return '\'$name\' 기기를 로그아웃할까요?';
  }

  @override
  String get devicesSignOutBody => '이 호스트에 다시 연결하려면 다시 로그인해야 해요.';

  @override
  String devicesSignedOut(String name) {
    return '\'$name\' 기기가 로그아웃되었어요';
  }

  @override
  String devicesSignOutUnconfirmed(String name) {
    return '\'$name\' 기기의 완전한 로그아웃을 확인하지 못했어요. 일부 로그인은 이미 해제되었을 수 있으니 잠시 후 다시 확인하세요.';
  }

  @override
  String get devicesSignOutNotFound => '해당 기기를 찾을 수 없어요. 이미 로그아웃되었을 수 있어요.';

  @override
  String get devicesSignOutInProgress => '로그아웃 중이에요. 잠시 후 다시 확인하세요.';

  @override
  String get devicesSignOutUnsupported => '이 기기의 로그인 방식은 원격으로 로그아웃할 수 없어요';

  @override
  String get devicesSignOutFailed => '로그아웃하지 못했어요. 다시 시도하세요.';

  @override
  String get dsImportTitle => 'DeepSeek 채팅 가져오기';

  @override
  String dsImportHint(int max) {
    return 'DeepSeek의 이전 대화를 이 워크스페이스로 가져와요. 대화 하나당 세션 하나로 저장되며 한 번에 최대 $max개까지 가져올 수 있어요.';
  }

  @override
  String get dsImportUnavailable => '이 호스트에서는 DeepSeek 채팅을 가져올 수 없어요';

  @override
  String get dsImportFromAccount => '호스트의 DeepSeek 계정에서 가져오기';

  @override
  String get dsImportFromAccountHint => '호스트가 DeepSeek에 내보내기를 요청한 뒤 다운로드해 가져와요. 몇 분 정도 걸릴 수 있어요.';

  @override
  String get dsImportFromArchive => '내보낸 ZIP 파일 선택';

  @override
  String get dsImportFromArchiveHint => 'DeepSeek 설정의 \'모든 채팅 내보내기\'에서 받은 파일이에요';

  @override
  String get dsImportStarting => '시작하는 중…';

  @override
  String get dsImportExporting => 'DeepSeek에서 내보내기를 준비하는 중…';

  @override
  String dsImportDownloading(String received, String total) {
    return '내보내기 파일 다운로드 중 $received / $total MB';
  }

  @override
  String dsImportProgress(int done, int total) {
    return '가져오는 중 $done / $total';
  }

  @override
  String get dsImportKeepsWritten => '중간에 취소하거나 연결이 끊어져도 이미 가져온 대화는 유지돼요';

  @override
  String dsImportDone(int count) {
    return '대화 $count개를 가져왔어요';
  }

  @override
  String dsImportSkipped(int count) {
    return '대화 $count개는 가져오지 못했어요';
  }

  @override
  String dsImportOmitted(int count) {
    return '한 번에 가져올 수 있는 한도를 초과해 $count개는 가져오지 못했어요';
  }

  @override
  String get dsImportOpen => '첫 번째 대화 열기';

  @override
  String get dsImportCancelled => '취소되었어요. 이미 가져온 대화는 유지돼요.';

  @override
  String get dsImportInterrupted => '연결이 끊어졌어요. 이미 가져온 대화는 유지되며 다시 가져올 수 있어요.';

  @override
  String get dsImportFailed => '가져오기에 실패했어요. 다시 시도하세요.';

  @override
  String get dsImportBusy => '호스트에서 다른 가져오기가 진행 중이에요. 잠시 후 다시 시도하세요.';

  @override
  String get dsImportSignedOut => '호스트에 DeepSeek 계정이 로그인되어 있지 않거나 가져올 대화가 없어요';

  @override
  String get dsImportExportTimeout => 'DeepSeek 내보내기 시간이 초과되었어요. 잠시 후 다시 시도하세요.';

  @override
  String get dsImportExportFailed => 'DeepSeek에서 내보내기 파일을 가져오지 못했어요. 잠시 후 다시 시도하세요.';

  @override
  String get dsImportTooLarge => '파일이 호스트에서 허용하는 크기 한도를 초과해요';

  @override
  String get dsImportNotExport => 'DeepSeek에서 내보낸 ZIP 파일이 아니거나 파일이 손상되었어요';

  @override
  String get dsImportEmpty => '내보내기 파일에 대화가 없어요';

  @override
  String get dsImportNoWorkspace => '이 워크스페이스는 더 이상 존재하지 않아요';

  @override
  String get dsImportPhaseExport => '내보내기';

  @override
  String get dsImportPhaseDownload => '다운로드';

  @override
  String get dsImportPhaseWrite => '저장';

  @override
  String get dsImportWriting => '세션 저장 중';

  @override
  String get devicesSignOutShort => '로그아웃';

  @override
  String get execHostTitle => '실행 위치';

  @override
  String get execHostLocal => '이 호스트';

  @override
  String get execHostLocalHint => '명령과 파일이 DSH가 실행 중인 기기에 유지돼요';

  @override
  String get execHostHint => '이 세션의 명령 실행과 파일 읽고 쓰기가 이루어지는 기기예요. 다른 컴퓨터는 SSH로 연결하며, 컴퓨터를 고른 뒤 폴더를 선택해요.';

  @override
  String get execHostPickFolder => '폴더 선택';

  @override
  String get execHostFailed => '변경하지 못했어요. 다시 시도하세요';

  @override
  String get execHostListFailed => '이 컴퓨터의 폴더를 불러오지 못했어요';

  @override
  String get execHostNoFolders => '여기에 폴더가 없어요';

  @override
  String get execHostTruncated => '폴더가 너무 많아 일부만 표시해요';

  @override
  String execHostRunHere(String folder) {
    return '\'$folder\'에서 실행';
  }

  @override
  String get execHostRunHereEmpty => '여기서 실행';

  @override
  String get execHostLocalPhone => '이 휴대폰';

  @override
  String get execHostLocalPhoneHint => '명령과 파일이 이 휴대폰에 유지돼요';

  @override
  String get execHostEmptyTitle => '실행할 수 있는 컴퓨터가 아직 없어요';

  @override
  String get execHostEmptyRemote => 'DSH가 실행 중인 컴퓨터의 ~/.ssh/config에 Host를 추가하면 여기에 표시돼요.';

  @override
  String get execHostEmptyLocal => '\'원격\'에서 추가한 컴퓨터가 여기에 표시돼요. 선택하면 대화는 휴대폰에 유지되면서 명령은 해당 컴퓨터에서 실행돼요.';

  @override
  String get execHostAdd => '컴퓨터 추가';

  @override
  String execHostConnecting(String host) {
    return '$host 연결 중…';
  }

  @override
  String get execHostPreparing => '처음 연결할 때는 이 컴퓨터에 실행 환경을 준비하므로 30초 정도 걸릴 수 있어요';

  @override
  String get execHostHome => '홈';

  @override
  String get execHostEnterPath => '경로 입력';

  @override
  String get execHostPathHint => '전체 경로';

  @override
  String execHostHiddenCount(int count) {
    return '숨김 폴더 $count개 더 있음';
  }

  @override
  String get execHostShowHidden => '표시';

  @override
  String get execHostErrNoFolder => '이 컴퓨터에 해당 폴더가 없어요';

  @override
  String get execHostErrUnknownHost => '이 컴퓨터는 더 이상 목록에 없어요';

  @override
  String get execHostErrRefused => '지금은 이 세션의 실행 위치를 변경할 수 없어요';

  @override
  String get execHostErrHostKey => '이 컴퓨터의 호스트 지문이 기록된 값과 달라 연결하지 않았어요';

  @override
  String get execHostErrAuth => '로그인이 거부되었어요. 사용자 이름과 키를 확인하세요';

  @override
  String get execHostErrNoHost => '이 컴퓨터를 찾을 수 없어요. 주소를 확인하세요';

  @override
  String get execHostErrConnRefused => '이 컴퓨터가 연결을 거부했어요. SSH가 켜져 있는지 확인하세요';

  @override
  String get execHostErrNetwork => '이 컴퓨터에 연결할 수 없어요. 네트워크를 확인하세요';

  @override
  String get execHostErrPrepare => '이 컴퓨터에 실행 환경을 준비하지 못했어요';

  @override
  String get execHostErrUnavailable => '이 컴퓨터에 연결할 수 없어요';

  @override
  String get remoteSshConnectionMode => '연결 방식';

  @override
  String get remoteSshModeAgentHostHelp => 'DSH 설치 없이 호스트에 Node 22+만 있으면 에이전트를 자동 관리하고 하이브에도 합류해요';

  @override
  String get remoteSshAgentHostFooter => '호스트에 Node 22+만 있으면 첫 연결 시 경량 에이전트 호스트를 자동으로 배치해요.';

  @override
  String get remoteSshJoinHive => '하이브 자동 합류';

  @override
  String get remoteSshJoinHiveHelp => '호스트를 전환하지 않고도 하이브에서 이 호스트의 에이전트를 바로 호출할 수 있어요';

  @override
  String get remoteRemoveHost => '호스트 제거';

  @override
  String remoteRemoveHostTitle(String name) {
    return '‘$name’을(를) 제거할까요?';
  }

  @override
  String get remoteRemoveHostBody => '이 기기와 호스트 간의 연결 권한을 해제합니다. 계정의 다른 기기에는 영향을 주지 않습니다. 다시 연결하려면 재페어링하거나 로그인하세요.';

  @override
  String remoteHostRemoved(String name) {
    return '‘$name’을(를) 제거했습니다';
  }

  @override
  String get remoteErrRemoveHostUnsupported => '이 서버는 아직 호스트 직접 제거를 지원하지 않습니다. 웹 콘솔에서 관리해 주세요.';

  @override
  String get remoteOpenConsoleShort => '웹 콘솔';

  @override
  String get remotePairEntry => 'QR 코드로 컴퓨터 페어링';

  @override
  String get remotePairTitle => '컴퓨터 페어링';

  @override
  String get remotePairSubtitle => 'Remote 계정 없이 바로 연결하며, DeepSeek 비밀번호나 로그인 자격 증명은 전송되지 않아요';

  @override
  String get remotePairNeedsDeepSeek => '먼저 DeepSeek에 로그인하세요';

  @override
  String get remotePairNeedsDeepSeekBody =>
      '먼저 DSH Go에서 DeepSeek 계정에 로그인해 주세요.\n\n페어링에는 이 휴대폰을 구분하기 위한 계정 ID만 사용되며, 비밀번호, 쿠키 또는 토큰은 전송되지 않아요.';

  @override
  String get remotePairScanHint => '컴퓨터 Remote 플러그인의 페어링 QR 코드를 비춰 주세요';

  @override
  String get remotePairPasteLink => '페어링 링크 붙여넣기';

  @override
  String get remotePairPasteEmpty => '클립보드에 페어링 링크가 없어요';

  @override
  String get remotePairScannerFailed => 'QR 스캐너를 사용할 수 없어요. 페어링 링크를 붙여넣어 계속하세요.';

  @override
  String get remotePairFromImage => '사진에서 인식';

  @override
  String get remotePairImageNoCode => '이 이미지에서 QR 코드를 찾지 못했어요';

  @override
  String get remotePairCameraDenied => '카메라 권한이 없어요. 시스템 설정에서 허용하거나 \'사진에서 인식\' 또는 \'페어링 링크 붙여넣기\'를 사용하세요.';

  @override
  String get remotePairCameraFailed => '카메라를 열 수 없어요. \'사진에서 인식\' 또는 \'페어링 링크 붙여넣기\'를 사용해 보세요.';

  @override
  String get remotePairSystemScan => '스캔';

  @override
  String get remotePairSystemScanHint => '시스템 스캐너를 사용하며, 앨범에서 스크린샷을 선택할 수도 있어요';

  @override
  String get remotePairReading => '페어링 정보를 읽는 중…';

  @override
  String get remotePairConfirmTitle => '이 컴퓨터에 연결할까요?';

  @override
  String get remotePairComputer => '컴퓨터';

  @override
  String get remotePairServer => '서버';

  @override
  String get remotePairFingerprint => '컴퓨터 지문';

  @override
  String get remotePairFingerprintHint => '컴퓨터의 Remote 플러그인에 표시된 지문과 일치하는지 확인한 뒤 계속하세요.';

  @override
  String get remotePairConfirm => '맞아요, 이 컴퓨터와 페어링';

  @override
  String get remotePairNotThis => '아니에요, 다시 스캔';

  @override
  String get remotePairClaiming => '인증 코드를 생성하는 중…';

  @override
  String get remotePairCodeTitle => '컴퓨터에 이 8자리 인증 코드를 입력하세요';

  @override
  String remotePairCodeSemantics(String digits) {
    return '인증 코드 $digits';
  }

  @override
  String get remotePairCodeHint => '컴퓨터의 Remote 플러그인에 입력한 뒤 \'연결 확인\'을 누르세요. 휴대폰에서는 기다리기만 하면 돼요.';

  @override
  String get remotePairOneAttempt => '기회는 한 번뿐이에요. 잘못 입력하면 페어링이 무효화되며, 컴퓨터에서 QR 코드를 새로 생성해 다시 스캔해야 해요.';

  @override
  String remotePairWaiting(String countdown) {
    return '컴퓨터 확인 대기 중 · $countdown 남음';
  }

  @override
  String get remotePairApproved => '컴퓨터에서 확인되었어요. 연결을 마무리하는 중…';

  @override
  String get remotePairCodeExpired => '인증 코드가 만료되었어요. 컴퓨터에서 QR 코드를 새로 생성해 주세요.';

  @override
  String remotePairConnecting(String name) {
    return '페어링 완료. $name 연결 중…';
  }

  @override
  String get remotePairFailedTitle => '페어링하지 못했어요';

  @override
  String remotePairOtherServerBody(String server) {
    return '이 QR 코드는 현재 Remote 서버와 다른 $server 서버에서 생성되었어요.\n\n해당 서버로 전환해 페어링을 계속할까요? 양쪽 로그인은 각각 유지돼요.';
  }

  @override
  String get remotePairSwitchServer => '서버 전환 후 계속';

  @override
  String get remotePairScanAgain => '다시 스캔';

  @override
  String get remotePairErrInvalidCode => 'DSH Go 페어링 QR 코드가 아니에요';

  @override
  String get remotePairErrOtherServer => '다른 Remote 서버의 QR 코드예요';

  @override
  String get remotePairErrUnsupported => '이 Remote 서버는 아직 QR 코드 페어링을 지원하지 않아요';

  @override
  String get remotePairErrExpired => 'QR 코드가 만료되었거나 이미 사용되었어요. 컴퓨터에서 새로 생성하세요.';

  @override
  String get remotePairErrCodeRejected => '인증 코드를 잘못 입력해 이번 페어링이 무효화되었어요. 컴퓨터에서 QR 코드를 새로 생성해 다시 스캔하세요.';

  @override
  String get remotePairErrCancelled => '페어링이 취소되었어요';

  @override
  String get remotePairErrAccountConflict =>
      '이 휴대폰에 컴퓨터와 다른 Remote 계정이 로그인되어 있어요.\n\n기존 로그인은 그대로 유지돼요. 변경하려면 먼저 현재 Remote 계정에서 로그아웃하세요.';

  @override
  String get remotePairErrIdentity => '기기 확인이 일치하지 않아 페어링을 중단했어요. 컴퓨터에서 QR 코드를 새로 생성하세요.';

  @override
  String get remotePairErrHostLimit => '이 계정에 연결할 수 있는 컴퓨터 수 한도에 도달했어요';

  @override
  String get remotePairErrNetwork => 'Remote 서버에 연결할 수 없어요. 네트워크를 확인한 뒤 다시 시도하세요.';

  @override
  String get remotePairErrFailed => '페어링을 완료하지 못했어요. 다시 스캔하세요.';

  @override
  String remotePairSwitchFailedTitle(String name) {
    return '\'$name\' 페어링 완료';
  }

  @override
  String get remotePairSwitchFailedBody => '하지만 아직 전환하지 못했어요. 다시 시도하거나 \'원격 호스트\'에서 직접 선택하세요.';

  @override
  String get remotePairDone => '완료';

  @override
  String get remotePairErrPinSave => '페어링은 완료되었지만 컴퓨터 지문을 저장하지 못했어요. 컴퓨터에서 QR 코드를 새로 생성해 다시 스캔하세요.';

  @override
  String get stateWorkspaceFilesHint => '현재 워크스페이스에 업로드된 파일:';

  @override
  String get stateRemoteUploadNameInvalid => '호스트에서 지원하지 않는 파일 이름이에요. 특수 문자를 빼거나 이름을 줄인 뒤 다시 시도하세요.';

  @override
  String get stateRemoteUploadWorkspaceUnavailable => '현재 채팅에 쓰기 가능한 작업 디렉터리가 없어요';

  @override
  String get stateRemoteUploadWorkspaceChanged => '작업 디렉터리가 변경되었어요. 확인한 뒤 다시 업로드하세요.';

  @override
  String get stateRemoteUploadLimit => '호스트가 업로드를 거부했어요. 파일 크기를 확인하거나 잠시 후 다시 시도하세요.';

  @override
  String get stateRemoteUploadUnsupported => '이 호스트는 파일 업로드를 지원하지 않아요. 호스트의 Remote 플러그인을 업데이트한 뒤 다시 연결하세요.';

  @override
  String get stateRemoteUploadTooLarge => '파일이 원격 업로드 프로토콜의 크기 제한을 초과해요';

  @override
  String get remoteWebTitle => 'DSH Web';

  @override
  String get remoteWebOpening => 'DSH Web 여는 중…';

  @override
  String get remoteWebFailed => 'DSH Web을 열지 못했어요';

  @override
  String get remoteWebRefresh => '홈 페이지 새로고침';

  @override
  String get remoteWebBusy => '접속자가 너무 많아요. 잠시 후 다시 시도하세요.';

  @override
  String get remoteWebPairingRequired => '연결 권한이 만료되었어요. 호스트에 다시 연결하거나 다시 페어링하세요.';

  @override
  String get remoteWebHostNotReady => '호스트 웹 페이지가 아직 준비되지 않았어요. DSH Web을 시작하고 Remote 플러그인을 0.6.6 이상으로 업데이트하세요.';

  @override
  String get remoteWebReconnect => '연결이 끊어졌어요. 호스트에 다시 연결한 뒤 열어 주세요.';

  @override
  String get remoteWebUnsafeUrl => '웹 주소를 확인할 수 없어 열기를 중단했어요. 호스트 설정을 확인하세요.';

  @override
  String get remoteWebExchangeRejected => '접근 인증에 실패했어요. 다시 시도하세요.';

  @override
  String get remoteWebSessionExpired => '웹 연결이 만료되었어요. 다시 시도하세요.';

  @override
  String get remoteWebPlatformUnavailable => '현재 플랫폼에서는 이 웹 진입점을 아직 지원하지 않아요. 기본 원격 화면을 사용해 주세요.';

  @override
  String get remoteWebTryAgain => '일시적으로 페이지를 열 수 없어요. 호스트 연결을 확인한 뒤 다시 시도하세요.';

  @override
  String get remoteWebUnavailable => '일시적으로 열 수 없어요. 잠시 후 다시 시도하세요.';

  @override
  String get riskDontShowAgain => '다시 보지 않기';

  @override
  String get riskAskAi => '잘 모르겠나요? AI에게 묻기';

  @override
  String get riskConfirmAlwaysAction => '항상 확인 건너뛰기';

  @override
  String get riskFullAccessAction => '전체 권한 켜기';

  @override
  String get riskAutoReviewAction => '자동 검토 켜기';

  @override
  String get riskAllowForChatTitle => '이 채팅에서 모두 허용할까요?';

  @override
  String get riskAllowForChatBody => '이 채팅의 이후 명령과 변경 작업은 묻지 않고 바로 실행돼요. 입력창 위에서 언제든 끌 수 있어요.';

  @override
  String get riskAllowForChatAction => '모두 허용';

  @override
  String riskAllowForRoomTitle(String name) {
    return '이 방에서 $name의 작업을 모두 허용할까요?';
  }

  @override
  String riskAllowForRoomBody(String name) {
    return '이 방에서 $name의 이후 명령과 편집이 묻지 않고 실행돼요. 멤버 권한에서 언제든 되돌릴 수 있어요.';
  }

  @override
  String riskAllowForRoomAction(String name) {
    return '$name 허용';
  }

  @override
  String get riskPetOverlayTitle => '다른 앱 위에 표시할까요?';

  @override
  String get riskPetOverlayBody => '시스템 설정에서 DSH Go에 \'다른 앱 위에 표시\' 권한을 허용하면 다른 앱 위에도 펫이 나타나요.';

  @override
  String get riskPetOverlayAction => '설정 열기';

  @override
  String get askAiTooltip => 'AI에게 묻기';

  @override
  String get askAiHelpTitle => '도움말';

  @override
  String get askAiHelpSubtitle => '궁금한 점은 AI에게 물어보세요';

  @override
  String askAiAboutApp(String question) {
    return 'DSH Go 앱 관련 질문: $question';
  }

  @override
  String askAiWithGuide(String question) {
    return 'DSH Go 앱 관련 질문: $question\n첨부된 사용 설명서를 바탕으로 답변해 주세요.';
  }

  @override
  String get askAiNoGuide => '이 호스트에는 DSH Go 사용 설명서가 없어 답변이 정확하지 않을 수 있어요';

  @override
  String get askAiQuestionOverview => 'DSH Go로 무엇을 할 수 있고, 어디서부터 시작하면 좋나요?';

  @override
  String get askAiQuestionPhoneControl => '휴대폰 제어는 어떻게 동작하고, 어떤 위험이 있나요?';

  @override
  String get askAiQuestionPhoneAlways => '휴대폰 제어에서 \'항상 확인 건너뛰기\'를 선택하면 어떻게 되며, \'매번 묻기\'보다 어떤 위험이 있나요?';

  @override
  String get askAiQuestionAppRules => '휴대폰 제어의 앱 목록은 어떤 용도이고, 은행이나 결제 앱을 허용하면 어떤 위험이 있나요?';

  @override
  String get askAiQuestionFullAccess => '\'전체 권한\'을 켜면 어떻게 되고, 어떤 위험이 있나요?';

  @override
  String get askAiQuestionPhoneFiles => '\'휴대폰 파일 접근\'을 켜면 AI가 어떤 파일을 읽고 수정할 수 있으며, 어떻게 끌 수 있나요?';

  @override
  String get askAiQuestionAllowForChat => '\'이 채팅에서 모두 허용\'은 어떤 작업을 허용하며, 어떻게 끌 수 있나요?';

  @override
  String get askAiQuestionPlugins => '플러그인으로 무엇을 할 수 있고, 서드파티 플러그인을 설치할 때 무엇을 주의해야 하나요?';

  @override
  String get askAiQuestionRemote => '내 컴퓨터나 서버는 어떻게 연결하고, 이 기기에서 직접 실행하는 것과 무엇이 다른가요?';

  @override
  String get rootTerminalTitle => 'Root 터미널';

  @override
  String get rootTerminalRevokedTitle => 'Root 권한이 회수되었습니다';

  @override
  String get rootTerminalRevokedBody =>
      'Root 플러그인이 꺼지거나 삭제되었거나 엔진이 안전 모드로 전환되어 모든 Root 프로세스를 종료했습니다. Root 플러그인을 다시 켠 뒤 여세요.';

  @override
  String get rootTerminalDenied => 'Root 관리자가 권한을 거부했습니다';

  @override
  String get rootSettingsTitle => 'Root 권한';

  @override
  String get rootSettingsProviders => '잠금 해제한 플러그인';

  @override
  String get rootSettingsAuthorized => 'Root 허용';

  @override
  String get rootSettingsAuthorizedYes => '허용됨';

  @override
  String get rootSettingsAuthorizedNo => '허용 안 됨';

  @override
  String get rootSettingsAuthorizedDone => 'Root 권한을 받았습니다';

  @override
  String get rootSettingsActivePty => '실행 중인 Root 터미널';

  @override
  String get rootSettingsPolicy => '플러그인 요청 확인 방식';

  @override
  String get rootPolicyAskEveryTime => '매번 확인';

  @override
  String get rootPolicyAskForWrites => '쓰기와 명령만 확인';

  @override
  String get rootPolicyTimedSession => '15분 동안 확인 안 함';

  @override
  String rootPolicyTimedSessionUntil(String time) {
    return '$time까지 확인하지 않음(화면을 잠그면 끝남)';
  }

  @override
  String get rootSettingsBridge => '플러그인의 Root 요청 허용';

  @override
  String get rootSettingsBridgeHint => '끄면 플러그인이 Root 요청을 전혀 보낼 수 없습니다. 켜도 각 요청은 위에서 정한 방식으로 확인합니다.';

  @override
  String get rootSettingsOpenTerminal => 'Root 터미널 열기';

  @override
  String get rootSettingsRevokeAll => '모든 Root 프로세스 종료';

  @override
  String get rootSettingsRevoked => '모든 Root 프로세스를 종료했습니다';

  @override
  String rootSettingsFailed(String code) {
    return '완료하지 못했습니다($code)';
  }

  @override
  String get rootAuthorizeRiskTitle => 'DSH Go에 Root 권한을 줄까요?';

  @override
  String get rootAuthorizeRiskBody =>
      '이어서 Root 관리자가 허용을 요청합니다. 허용하면 켜져 있는 Root 플러그인이 UID 0으로 시스템 파일을 읽고 쓰며 명령을 실행할 수 있고, 매번 정한 방식대로 확인합니다.';

  @override
  String get rootAuthorizeRiskAction => 'Root 허용';

  @override
  String get rootPolicyRiskTitle => 'Root 요청 확인을 완화할까요?';

  @override
  String get rootPolicyRiskBody =>
      '플러그인의 일부 Root 작업은 더 이상 하나씩 묻지 않습니다. 실수로 시스템이 망가지거나 데이터가 유출될 수 있습니다. 언제든 \'매번 확인\'으로 되돌릴 수 있습니다.';

  @override
  String get rootPolicyRiskAction => '확인 완화';

  @override
  String get rootTerminalRiskTitle => 'Root 터미널을 열까요?';

  @override
  String get rootTerminalRiskBody => '이 휴대전화의 UID 0 터미널로, 샌드박스 밖에 있습니다. 입력하는 명령은 시스템에 바로 적용되어 휴대전화가 부팅되지 않을 수도 있습니다.';

  @override
  String get rootTerminalRiskAction => 'Root 터미널 열기';

  @override
  String get androidShellRootRiskTitle => 'AI Shell이 Root로 명령을 실행하게 할까요?';

  @override
  String get androidShellRootRiskBody =>
      'AI가 시작한 명령은 UID 0으로 실행되어 어떤 시스템 파일이든 바꿀 수 있습니다. 명령마다 확인은 필요하지만, 확인 전에 내용을 꼭 살펴보세요.';

  @override
  String get androidShellRootRiskAction => 'Root 사용';

  @override
  String get selfUpdateRootRiskTitle => 'Root로 업데이트를 조용히 설치할까요?';

  @override
  String get selfUpdateRootRiskBody =>
      '서명을 확인한 이 업데이트를 UID 0으로 바로 설치하며, 시스템 설치 확인 창은 뜨지 않습니다. Root 관리자가 먼저 허용을 요청할 수 있습니다.';

  @override
  String get selfUpdateRootRiskAction => 'Root로 설치';

  @override
  String get androidShellRootBackend => 'Root';

  @override
  String get androidShellErrorRootPluginRequired => 'Root 플러그인이 꺼지거나 삭제되었습니다. 다시 켜거나 Shizuku / ADB로 바꾸세요.';

  @override
  String get androidShellErrorRootCancelled => 'Root 허용이 취소되었습니다';

  @override
  String get androidShellErrorRootStartFailed => 'Root 채널을 시작하지 못했습니다. Root 관리자가 허용했는지 확인하세요';

  @override
  String get androidShellRootHint => 'Root 백엔드는 UID 0으로 명령을 실행하며 하나씩 확인해야 합니다. Root 플러그인이 켜져 있을 때만 쓸 수 있습니다.';

  @override
  String get androidShellConnectRoot => 'Root 채널 연결';

  @override
  String get androidShellRootAvailable => 'Root 플러그인 켜짐';

  @override
  String get selfUpdateRoot => 'Root';

  @override
  String get selfUpdateSecurityNoteRoot =>
      '모든 방식은 서명과 시스템 보안 정책을 따르며 검사 생략을 보장하지 않습니다. Root 방식은 켜져 있는 Root 플러그인이 제공하며, 실패해도 방식을 자동으로 바꾸지 않습니다.';

  @override
  String get selfUpdateRootHint => '검증된 이 앱의 업데이트만 UID 0으로 설치합니다. Root 관리자가 허용을 요청할 수 있습니다.';

  @override
  String get phoneRuntimeUpgradeBase =>
      '새 엔진이 현재 Linux 환경과 호환되지 않을 수 있어 업데이트를 일시 중지했어요. 기존 환경과 설치한 도구는 그대로 안전해요.\n\n먼저 전체 백업을 만든 뒤 유지 관리자에게 마이그레이션을 문의해 주세요. 앱을 초기화하거나 삭제하지 마세요.';

  @override
  String get phoneRuntimeUpgradeManifest =>
      '런타임 업데이트 매니페스트 검증에 실패해 업데이트를 일시 중지했어요. 기존 환경은 그대로 안전해요. 설치 파일을 확인하고 유지 관리자에게 문의해 주세요. 환경을 초기화하지 마세요.';

  @override
  String get phoneRuntimeUpgradeInterrupted =>
      '런타임 업그레이드가 도중에 중단되었지만 데이터와 복구 파일은 안전해요. 다시 설치해 보시고, 그래도 실패하면 환경을 초기화하거나 복구 폴더를 삭제하지 말고 진단 정보를 내보내 유지 관리자에게 문의해 주세요.';

  @override
  String get phoneRuntimeUpgradeSymlink =>
      '시스템 경로에 사용자 지정 심볼릭 링크가 감지되어 오류 방지를 위해 업데이트를 일시 중지했어요. 기존 환경은 그대로 안전해요. 백업 후 유지 관리자에게 문의해 주세요.';

  @override
  String get phoneRuntimeUpgradeRunning =>
      '이전 엔진이나 백그라운드 프로세스가 아직 완전히 종료되지 않아 업데이트를 시작하지 않았어요. 로컬 엔진을 중지하고 정리가 끝난 뒤 다시 시도해 주세요. 환경을 초기화할 필요는 없어요.';

  @override
  String get schemaDocumentationTitle => '필드 설명';

  @override
  String get schemaDocumentationOverview => '개요';

  @override
  String get schemaDocumentationEach => '각 항목';

  @override
  String schemaDocumentationPosition(int position) {
    return '$position번째 항목';
  }

  @override
  String schemaDocumentationOption(int option) {
    return '옵션 $option';
  }

  @override
  String get searchApiKey => 'API 키';

  @override
  String get searchNeedsLocal => '로컬 엔진 연결 시 사용 가능';

  @override
  String get searchNeedsPhoneControl => '휴대폰 제어를 켜면 사용 가능';

  @override
  String get searchNeedsNativeUi => '네이티브 인터페이스에서 사용 가능';

  @override
  String get searchNeedsEngineField => '현재 호스트가 지원할 때 사용 가능';

  @override
  String get searchNeedsAnimations => '애니메이션이 켜져 있을 때 사용 가능';

  @override
  String get searchNeedsWorkshop => '이 빌드에는 워크숍이 포함되어 있지 않아요';

  @override
  String get searchNeedsChat => '채팅이 열려 있을 때 사용 가능';

  @override
  String get searchKwTheme => '화면 스타일,배색,색상,테마 색,강조 색,아이콘,appearance,theme';

  @override
  String get searchKwPets => '펫,작은 고래,데스크톱 펫,플로팅,고래,pet,overlay';

  @override
  String get searchKwPerformance => '절전,부드러움,버벅임,발열,경량,전체,성능,performance';

  @override
  String get searchKwVoice => '음성 인식,마이크,받아쓰기,말하기,음성,소리내어 읽기,음성 통화,전화,TTS,소리,voice';

  @override
  String get searchKwVoiceReading => '읽어주기,읽기 음성,TTS,목소리,스텔라,타이드,음성,reading voice';

  @override
  String get searchKwNotifications => '알림,푸시,배너,메시지,벨소리,notifications';

  @override
  String get searchKwReplyPrefs => '선호,내 소개,자기소개,답변 스타일,호칭,AGENTS.md,preferences';

  @override
  String get searchKwSharedLinks => '공유 링크,링크,공개 링크,공유,shared links';

  @override
  String get searchKwPhone => '접근성,휴대폰 제어,자동 클릭,대리 조작,탭,accessibility,phone control';

  @override
  String get searchKwAppRules => '목록,차단 목록,허용 목록,금지,앱 목록,app rules';

  @override
  String get searchKwDnd => '방해 금지,Shizuku,Sui,root,ADB,백그라운드 제어,dnd';

  @override
  String get searchKwEngine => '엔진,런타임,시작,중지,재시작,DSH,engine';

  @override
  String get searchKwBackground => '백그라운드 유지,백그라운드,배터리 최적화,자동 시작,강제 종료,절전,background';

  @override
  String get searchKwSystemAccess => '권한 목록,권한 허용,플로팅 창,접근성,백그라운드 팝업,마이크,파일 접근,알림 권한,제한된 설정,permissions';

  @override
  String get searchKwDiagnostics => '로그,문제 해결,진단 패키지,문제 신고,오류,diagnostics';

  @override
  String get searchKwModels => '모델 제공업체,제공업체,모델 변경,OpenRouter,ChatGPT,Claude,models';

  @override
  String get searchKwEngineParams => '엔진 설정,고급,매개변수,서브 에이전트,명령 실행,engine settings';

  @override
  String get searchKwSubagent => '서브 에이전트 설정,재귀,동시 실행,하위 작업,subagent';

  @override
  String get searchKwAgentLoop => '루프,병렬,도구 호출,agent loop';

  @override
  String get searchKwShell => '명령,시간 초과,출력,터미널,Shell,bash';

  @override
  String get searchKwWebSearch => '검색,웹 검색,인터넷,API 키,web search';

  @override
  String get searchKwGeneral => '일반,웹 설정,general';

  @override
  String get searchKwPluginInventory => '플러그인 목록,설치된 플러그인,plugin inventory';

  @override
  String get searchKwPlugins => '확장,마켓,플러그인 설치,플러그인 마켓,plugins';

  @override
  String get searchKwAllFeatures => '기능,카탈로그,전체 기능,all features';

  @override
  String get searchKwAccount => '계정,잔액,충전,로그인,로그아웃,API 키,사용량,DeepSeek,account';

  @override
  String get searchKwRemote => '원격,SSH,컴퓨터,서버,DSH Remote,컴퓨터 연결,remote';

  @override
  String get searchKwPermission => '권한,묻지 않기,확인,승인,자동 허용,읽기 전용,전체 권한,명령 자동 실행,permissions';

  @override
  String get searchKwAgentPresets => '프리셋,모드,작업 방식,agent presets';

  @override
  String get searchKwUiMode => '네이티브,웹,웹 모드,인터페이스,화면 전환,ui mode';

  @override
  String get searchKwLanguage => '한국어,중국어,영어,일본어,러시아어,스페인어,언어,Korean,English,locale';

  @override
  String get searchKwAutoCommands => '묻지 않기,확인 안 함,자동 허용,전체 권한,확인 건너뛰기,auto approve';

  @override
  String get searchKwPhoneFiles => '저장소,파일,앨범,다운로드,휴대폰 저장소,phone files';

  @override
  String get searchKwVisualReplies => '차트,카드,시각화,옵션,visual replies';

  @override
  String get searchKwTextSize => '글자 크기,글꼴,폰트 크기,큰 글씨,text size';

  @override
  String get searchKwTableTint => '표,배경색,헤더,줄무늬,행 배경,table tint';

  @override
  String get searchKwFoldTurns => '접기,축소,과정,단계,collapse';

  @override
  String get searchKwWebPhoneLayout => '웹 모바일 레이아웃,레이아웃,web phone layout';

  @override
  String get searchKwShareConfig => '공유,설정 내보내기,공유 코드,설정,share code';

  @override
  String get searchKwOpenWeb => '웹 버전,웹,브라우저,공식 웹,DSH Web';

  @override
  String get searchKwSafeMode => '안전 모드,일반 모드 복구,문제 해결,플러그인 충돌,safe mode';

  @override
  String get searchKwVersion => '버전,정보,빌드,version,about';

  @override
  String get searchKwUpdate => '업데이트,업그레이드,새 버전,update';

  @override
  String get searchKwUpdateAuto => '자동 업데이트,업데이트 확인,auto update';

  @override
  String get searchKwHelp => '도움말,가이드,AI에게 묻기,사용법,설명서,help';

  @override
  String get searchKwCommunity => '커뮤니티,그룹,포럼,피드백,community';

  @override
  String get searchKwStar => 'GitHub,별표,스타,응원,star';

  @override
  String get searchKwLicenses => '라이선스,오픈소스,License,licenses';

  @override
  String get searchKwDarkMode => '다크,라이트,어두운 모드,야간,다크 모드,시스템 설정,화면 스타일,dark mode';

  @override
  String get searchKwAccent => '색상,테마 색,강조 색,배경화면,색상 추출,accent';

  @override
  String get searchKwTileStyle => '아이콘 스타일,타일,tile style';

  @override
  String get searchKwAppIcon => '앱 아이콘,런처 아이콘,아이콘,app icon';

  @override
  String get searchKwPetSize => '펫 크기,펫 사이즈,pet size';

  @override
  String get searchKwPetQuiet => '조용히,펫 조용히,pet quiet';

  @override
  String get searchKwPetOutside => '플로팅 창,데스크톱 펫,펫 플로팅,overlay';

  @override
  String get searchKwPetDisplayWhen => '펫 표시,표시 시점,pet display';

  @override
  String get searchKwPetFade => '흐려짐,페이드,투명,항상 선명,fade';

  @override
  String get searchKwPetOverlayShows => '플로팅 컴패니언,하우스 컴패니언,픽셀 펫,Live2D,overlay';

  @override
  String get searchKwPetOverlayFraming => '프레이밍,전신,상반신,framing';

  @override
  String get searchKwWorkshop => '워크숍,펫 다운로드,컴패니언 다운로드,펫 공유,게시,workshop';

  @override
  String get searchKwBlur => '블러,유리,흐림,blur,glass';

  @override
  String get searchKwAnimations => '애니메이션,모션,동작 줄이기,animations';

  @override
  String get searchKwFluidMotion => '플루이드,탄성,바운스,글로우,부드러움,fluid motion';

  @override
  String get searchKwMotionDetails => '모션 세부 설정,점진적 블러,빛 스캔,스크램블,툴바,motion details';

  @override
  String get searchKwNotifyEnabled => '알림 스위치,알림 끄기,notifications';

  @override
  String get searchKwNotifyDone => '완료 알림,응답 완료,reply done';

  @override
  String get searchKwNotifyFailed => '오류 알림,실패,중지,error';

  @override
  String get searchKwNotifyApproval => '승인 알림,확인 알림,approval';

  @override
  String get searchKwNotifyQuestion => '질문 알림,question';

  @override
  String get searchKwNotifyLive =>
      '다이내믹 아일랜드,실시간 알림,실시간 현황,Fluid Cloud,Super Island,Now Bar,상태 표시줄 진행,잠금 화면 진행,live activity';

  @override
  String get searchKwNotifySystem => '소리,배너,잠금 화면,시스템 알림,system notifications';

  @override
  String get searchKwPhoneConfirm => '묻지 않기,확인 건너뛰기,매번 묻기,항상 확인 건너뛰기,확인,phone confirm';

  @override
  String get searchKwPhoneAutoCollapse => '플로팅 바,접기,플로팅 버블,floating bar';

  @override
  String get searchKwPhoneEdgeGlow => '가장자리 빛,글로우,빛 효과,테두리,edge glow';

  @override
  String get searchKwPhoneSystemIsland => '다이내믹 아일랜드,Super Island,Fluid Cloud,캡슐,실시간 알림,플로팅 바,island';

  @override
  String get searchKwPhoneReturn => '돌아오기,완료 후 복귀,return';

  @override
  String get searchKwPhoneBackgroundGuide => '백그라운드 확인,앱으로 돌아오기,background confirmation';

  @override
  String get searchKwAutoStart => '자동 시작,부팅 시 실행,auto start';

  @override
  String get searchKwAutoSafe => '안전 모드,자동 안전 모드,safe mode';

  @override
  String get searchKwEngineReset => '초기화,지우기,복원,reset';

  @override
  String get searchKwEngineUninstall => '제거,런타임 삭제,공간 확보,uninstall';

  @override
  String get searchKwWorkspaceRecovery => '워크스페이스,인덱스,복구,채팅 안 열림,채팅 사라짐,대화 복구,workspace recovery';

  @override
  String get searchKwWorkspaceShare => '워크스페이스 공유,SAF,폴더,MT Manager,디렉터리 공유,외부 접근,workspace';

  @override
  String get searchKwRootMaintenance => '루트 디렉터리,유지보수 모드,rootfs,라이브러리 복구,libc,SAF,시작 잠금,chroot';

  @override
  String get searchKwOpenDocumentsUi => '파일 관리자,마운트,SAF,Material Files,MT Manager,폴더 보기,DocumentsUI';

  @override
  String get searchKwAddProvider => '모델 추가,새 제공업체,사용자 지정 모델,Base URL,add provider';

  @override
  String get searchKwSubagentDepth => '재귀 깊이,단계 수,depth';

  @override
  String get searchKwParallelCalls => '병렬,동시 호출,parallel';

  @override
  String get searchKwCommandTimeout => '시간 초과,명령 시간 초과,제한 시간,timeout';

  @override
  String get searchKwWebSearchKey => '검색 키,웹 검색 키,search key';

  @override
  String get searchKwChatLogUpload => '개인 정보,로그,로그 업로드,대화 로그,privacy,logs';

  @override
  String get searchKwPairComputer => '컴퓨터,QR 스캔,페어링,데스크톱,LAN,pair';

  @override
  String get searchKwAddSshHost => 'SSH,호스트 추가,컴퓨터 연결,ssh';

  @override
  String get searchKwRemoteAutoConnect => '자동 연결,시작 시 연결,auto connect';

  @override
  String get searchKwPermissionCurrent => '이 채팅에서 모두 허용,이 채팅,현재 권한,allow for chat';

  @override
  String get searchKwPermissionDefault => '기본 권한,읽기 전용,워크스페이스 내 수정,전체 권한,명령 자동 실행,묻지 않기,default permission';

  @override
  String get searchSettingsHint => '설정 검색';

  @override
  String get searchSuggestDark => '다크 모드';

  @override
  String get searchSuggestBackground => '백그라운드 실행';

  @override
  String get searchSuggestPermission => '권한';

  @override
  String get searchSuggestTextSize => '글자 크기';

  @override
  String get searchCommon => '자주 찾는 설정';

  @override
  String get searchRecent => '최근 검색';

  @override
  String get searchFeatures => '기능';

  @override
  String get searchNoResults => '일치하는 설정이 없어요';

  @override
  String searchAskAi(String query) {
    return 'AI에게 묻기: \'$query\'';
  }

  @override
  String get searchKwPersonalization => '개인화,선호,스타일,습관,personalization';

  @override
  String get searchKwInterface => '네이티브,웹,웹 모드,웹 버전,일반 설정,interface';

  @override
  String get searchKwPrivacy => '개인 정보,데이터,로그,공유,통계,privacy';

  @override
  String get searchKwAbout => '정보,버전,업데이트,라이선스,DSH Go,about';

  @override
  String get searchKwPhoneConfirmEntry => '확인 방식,휴대폰 제어,확인 건너뛰기,confirmation';

  @override
  String get searchKwWebCodingView => '코드 보기,작업 보기,웹 버전,coding view';

  @override
  String get searchKwWebCollapse => '작업 단계,접기,축소,웹 버전,collapse';

  @override
  String get searchKwWebBusySend => '전송,대기열,중간 입력,AI 작업 중,send,queue';

  @override
  String get searchKwPluginsMarket => '플러그인 마켓,플러그인 설치,마켓,플러그인 찾기,marketplace';

  @override
  String get searchKwUsageStats => '통계,사용 통계,익명,개인 정보,데이터,개선,분석,usage stats';

  @override
  String get searchKwQuickPanel => '왼쪽 스와이프,빠른 실행,제스처,스와이프,메뉴,사용자 지정 메뉴,단축키,quick panel';

  @override
  String get searchNeedsSlimShown => '간편 모드에서 숨겨져 있어요';

  @override
  String get searchKwSlimMode => '간편,간단히,숨기기,정리,기능 많음,컴패니언,하우스,태번,데스크톱 펫,펫,고래섬,커뮤니티,포럼,simple mode';

  @override
  String get searchKwAgents => '에이전트,Agent,Claude,Codex,Antigravity,agy,외부 에이전트,에이전트 로그인,권한 모드,권한 건너뛰기';

  @override
  String get searchKwAgentChannels => '사용자 지정 채널,서드파티 채널,릴레이,집계 서비스,API 키,공식 로그인,OAuth,로컬 게이트웨이,채널 전환';

  @override
  String get selfUpdateTransport => '설치 경로';

  @override
  String get selfUpdateSystem => '일반 설치 (기본값)';

  @override
  String get selfUpdateShizuku => 'Shizuku';

  @override
  String get selfUpdateAdb => '로컬 ADB';

  @override
  String get selfUpdateSecurityNote =>
      '모든 방식은 APK 서명과 시스템 보안 정책을 따르며 보안 검사가 실행될 수 있어요. root는 지원하지 않으며 실패해도 경로를 자동으로 바꾸지 않아요.';

  @override
  String get selfUpdateNativeConfirm =>
      '검증된 이 앱의 업데이트만 설치하며 시스템 팝업 확인이 필요해요. Shizuku 권한 부여가 곧바로 설치 승인을 뜻하지 않으며 휴대폰 제어를 켤 필요도 없어요.';

  @override
  String get selfUpdateAuthorize => '업데이트용 Shizuku 권한 요청';

  @override
  String get selfUpdateRefresh => '채널 상태 새로고침';

  @override
  String selfUpdateShizukuStatus(String status) {
    return 'Shizuku: $status';
  }

  @override
  String get selfUpdateReady => '승인됨';

  @override
  String get selfUpdatePermissionRequired => '먼저 Shizuku를 설치하고 실행한 뒤 권한을 허용해 주세요';

  @override
  String get selfUpdateUnsupportedIdentity => 'shell(UID 2000)만 지원하며 root나 다른 권한은 지원하지 않아요';

  @override
  String get selfUpdateAdbHint =>
      '이 기기의 무선 디버깅 페어링을 재사용하며 설치를 누를 때만 연결해요. 휴대폰 제어나 AI Shell을 켤 필요는 없어요. 페어링 코드와 포트는 저장하거나 로그에 남기지 않아요.';

  @override
  String get selfUpdatePairing => 'Android Shell 페어링 안내 열기';

  @override
  String get selfUpdateAdbPaired => '로컬 ADB 페어링됨';

  @override
  String get selfUpdateAdbNotPaired => '로컬 ADB 페어링되지 않음';

  @override
  String get selfUpdatePendingTitle => '설치 결과 확인 중';

  @override
  String get selfUpdatePendingMessage =>
      '시스템에서 아직 설치 중일 수 있으며 자동 재시도나 경로 전환은 하지 않아요. 시스템 알림을 확인한 뒤 아래에서 설치 상태를 확인해 주세요.';

  @override
  String get selfUpdateUnknownTitle => '설치 결과를 알 수 없음';

  @override
  String get selfUpdateUnknownMessage => '시간 초과나 연결 해제가 곧 설치 실패를 뜻하지는 않아요(자동 재시도 및 경로 전환 없음). 먼저 실제 설치 상태를 확인해 주세요.';

  @override
  String get selfUpdateReadResult => '실제 설치 상태 확인';

  @override
  String get selfUpdateVerifiedTitle => '설치된 버전 확인 완료';

  @override
  String selfUpdateVerifiedVersion(String version, int code) {
    return '현재 버전은 $version (빌드 $code)이며 네이티브 검증을 통과했어요.';
  }

  @override
  String get selfUpdateFailedTitle => '설치가 완료되지 않았어요';

  @override
  String get selfUpdateFailedMessage => '이번 설치에 실패했어요. 시스템 안내와 오류 코드를 확인한 뒤 설치 경로를 직접 골라 다시 시도해 주세요.';

  @override
  String selfUpdateErrorCode(String code) {
    return '오류 코드: $code';
  }

  @override
  String get selfUpdateEndWaiting => '대기 종료';

  @override
  String get selfUpdateEndWaitingNote =>
      '시스템 설치가 끝난 것을 확인한 뒤 종료해 주세요. 대기 상태만 지우며 시스템 설치를 취소하거나 자동 재시도하지 않아요. 다시 설치하려면 시스템 확인이 필요해요.';

  @override
  String get backupRecordFailed => '복구 기록을 기기에 저장하지 못했어요. 위의 대화 ID를 메모해 두고 대상 호스트에서 확인한 뒤 중복 가져오기 하지 마세요.';

  @override
  String get backupSearchKeywords => '백업,복구,마이그레이션,대화 복사,동기화,backup,restore';

  @override
  String get backupTitle => '대화 백업';

  @override
  String get backupHint =>
      '대화를 휴대폰에 저장해 두면 다른 호스트의 워크스페이스에도 복구할 수 있어요. 복구 시 새 대화가 생성되며 첨부 파일, 소스 파일, 대화 간 연결은 포함되지 않아요.';

  @override
  String get backupCancelled => '취소했어요. 이전에 저장한 백업은 그대로 사용할 수 있어요.';

  @override
  String get backupUnknown => '복구 결과를 알 수 없어 자동으로 다시 가져오지 않아요. 대상 호스트에 다시 연결해 조회하거나 대상 기기에서 직접 확인해 주세요.';

  @override
  String backupPartial(String id) {
    return '대상 호스트에 대화가 생성되었지만(ID: $id) 기록이 일부 누락되었을 수 있어요. 먼저 확인하고 중복 가져오기 하지 마세요.';
  }

  @override
  String backupFailed(String code) {
    return '작업에 실패했어요($code). 네트워크와 저장 공간을 확인한 뒤 다시 시도해 주세요.';
  }

  @override
  String backupSaved(int count) {
    return '백업 $count개를 저장했어요.';
  }

  @override
  String backupSavedCloseFailed(int count) {
    return '백업 $count개를 저장했어요. 원본 호스트의 내보내기 세션이 즉시 닫히지 않았지만 연결이 끊기거나 유휴 상태가 되면 자동으로 해제돼요.';
  }

  @override
  String backupRestoreConfirm(String title, String workspace) {
    return '\'$title\' 대화를 \'$workspace\' 워크스페이스로 복구할까요? 기존 기록을 덮어쓰지 않고 새 대화를 만들어요.';
  }

  @override
  String backupRestored(String id) {
    return '복구 완료, 새 대화: $id';
  }

  @override
  String backupRestoredDetached(String id) {
    return '기록은 복구되었지만 워크스페이스에 연결되지 않았어요(ID: $id). 대상 호스트에서 직접 찾아보시고 중복 가져오기 하지 마세요.';
  }

  @override
  String get backupOriginalDevice => '원래 Remote 기기 신원으로 대상 호스트에 다시 연결한 뒤 조회해 주세요.';

  @override
  String get backupStorageFailed => '백업을 읽지 못했어요. 앱 저장 공간과 시스템 키를 확인해 주세요. 기존 백업은 지워지지 않고 안전해요.';

  @override
  String get backupConnectHost => '페어링된 Remote 호스트에 연결하면 백업하거나 복구할 수 있어요.';

  @override
  String get backupNoWorkspace => '호스트 워크스페이스를 불러오는 중… 아직 없다면 호스트에서 먼저 만들어 주세요.';

  @override
  String get backupWorkspace => '전체 워크스페이스';

  @override
  String get backupToPhone => '휴대폰에 백업';

  @override
  String get backupExportUnsupported => '이 호스트는 아직 내보내기를 지원하지 않아요. Remote 플러그인을 먼저 업데이트해 주세요.';

  @override
  String get backupImportUnsupported => '이 호스트는 아직 복구를 지원하지 않아요. Remote 플러그인을 먼저 업데이트해 주세요.';

  @override
  String get backupPending => '확인이 필요한 복구';

  @override
  String get backupCheck => '조회';

  @override
  String get backupAcknowledge => '대상 호스트에서 확인 완료';

  @override
  String get backupAcknowledgeConfirm => '대상 호스트에서 확인을 마치셨나요? 이 확인 대기 기록을 지우면 다시 수동으로 가져올 수 있지만 중복 대화가 생길 수 있어요.';

  @override
  String get backupOnPhone => '휴대폰의 백업';

  @override
  String get backupEmpty => '아직 저장된 백업이 없어요. 백업은 이 휴대폰에만 저장되며 앱을 삭제하면 함께 사라져요.';

  @override
  String get backupRestore => '현재 워크스페이스로 복구';

  @override
  String get backupDeleteConfirm => '이 휴대폰의 백업과 복구 기록을 삭제할까요? 호스트의 원본 대화는 영향을 받지 않아요.';

  @override
  String get shellDeletePermanently => '영구 삭제';

  @override
  String get shellDeleteNoUndo => '되돌릴 수 없으며 보관과는 달라요';

  @override
  String get shellDeleteChecking => '이 호스트가 영구 삭제를 지원하는지 확인 중…';

  @override
  String get shellDeleteUnsupported => '이 호스트는 영구 삭제를 지원하지 않아요. 대신 보관을 사용해 주세요.';

  @override
  String get shellDeleteUnavailable => '영구 삭제를 지금 사용할 수 없어요. 호스트에 다시 연결하거나 업데이트해 주세요(자동 보관되지 않았어요).';

  @override
  String shellDeleteChatConfirmation(String title) {
    return '\'$title\' 채팅을 영구 삭제할까요?';
  }

  @override
  String shellDeleteChatsConfirmation(int count) {
    return '채팅 $count개를 영구 삭제할까요?';
  }

  @override
  String get shellDeleteWarning =>
      '선택한 채팅과 하위 서브 에이전트 채팅이 영구 삭제되며 되돌릴 수 없어요.\n\n작업 폴더, 파일, 분기된 채팅, 공유 첨부 파일, 클라우드 공유는 그대로 남아요(클라우드 공유는 별도로 삭제해야 해요). 실행 중이거나 예약 작업이 있는 채팅은 건너뛰어요.';

  @override
  String get shellDeleteOwnerChanged => '호스트나 연결이 바뀌어 이전 확인이 무효가 되었어요. 취소한 뒤 다시 진행해 주세요.';

  @override
  String get shellDeletingChats => '채팅 삭제 중…';

  @override
  String shellChatsDeleted(int count) {
    return '채팅 $count개를 영구 삭제했어요';
  }

  @override
  String shellDeletePartial(int deleted, int failed) {
    return '$deleted개 삭제됨, $failed개 실패';
  }

  @override
  String get shellDeleteRunning => '실행 중인 작업(활성 작업 및 예약 작업 포함)을 먼저 중지해 주세요.';

  @override
  String get shellDeleteRelated => '이 채팅에 예약 작업이 남아 있어 호스트가 삭제를 차단했어요.';

  @override
  String get shellDeleteWriterHeld => '다른 프로세스가 이 채팅을 사용 중이에요. 먼저 닫은 뒤 다시 시도해 주세요.';

  @override
  String get shellDeleteNotFound => '호스트에서 이 채팅을 찾을 수 없어요. 목록을 새로고침해 주세요.';

  @override
  String get shellDeleteConnectionLost => '연결이 끊어져 삭제 여부를 확인할 수 없어요. 먼저 채팅 목록을 새로고침해 주세요.';

  @override
  String get shellDeleteArchivePending => '이 채팅은 보관 처리 중이에요. 완료되거나 취소된 뒤에 삭제해 주세요.';

  @override
  String get shellDeleteInventoryChanged => '채팅 목록이 방금 변경되었어요. 새로고침한 뒤 다시 선택해 주세요.';

  @override
  String get shellDeleteProtocolError => '삭제되었는지 확실하지 않아요. 목록을 새로고침해 확인해 주세요.';

  @override
  String get shellDeleteNotAttempted => '아직 삭제가 실행되지 않았어요. 목록을 확인한 뒤 다시 시도해 주세요.';

  @override
  String get shellDeleteFailed => '호스트에서 삭제 완료를 확인하지 못했어요. 새로고침한 뒤 다시 결정해 주세요.';

  @override
  String get setupAppearanceTitle => '화면 스타일 선택';

  @override
  String get setupAppearanceMessage => '설정에서 언제든 바꿀 수 있어요';

  @override
  String get setupLightMode => '라이트 모드';

  @override
  String get setupCapsulePreparing => '런타임 준비 중';

  @override
  String setupCapsuleProgress(int percent) {
    return '런타임 $percent%';
  }

  @override
  String setupCapsuleProgressSemantics(int percent) {
    return '런타임 준비 중, $percent% 완료';
  }

  @override
  String get setupCapsuleReady => '런타임 준비 완료';

  @override
  String get setupCapsuleFailed => '설치 실패';

  @override
  String get setupWaitingBody => '준비가 끝나면 자동으로 이동해요';

  @override
  String get setupNotifyWhenDone => '완료되면 알려드릴게요';

  @override
  String get setupAwaitSignIn => '준비되면 DeepSeek 로그인 화면이 자동으로 열려요';

  @override
  String get shellApiKeyPrefixWarning => 'DeepSeek 키는 보통 sk-로 시작해요. 잘못 복사하지 않았는지 확인해 주세요.';

  @override
  String get shellApiKeyIncompleteWarning => '키가 완전하지 않아 보여요. 전체 문자열을 복사했는지 확인해 주세요.';

  @override
  String get shellBrowserUrlCopied => '브라우저를 열지 못해 주소를 복사했어요.';

  @override
  String get shellSaveTryAgain => '저장하지 못했어요. 다시 시도해 주세요.';

  @override
  String get shellApiKeyUpdated => 'API 키를 업데이트했어요';

  @override
  String get shellReplaceApiKey => 'API 키 변경';

  @override
  String get shellEnterApiKey => 'API 키 입력';

  @override
  String get shellApiKeyBilling => '요금은 DeepSeek 오픈 플랫폼에서 사용량에 따라 청구돼요';

  @override
  String get shellSaving => '저장 중';

  @override
  String get shellSaveContinue => '저장 후 계속';

  @override
  String get shellSetUpLater => '나중에 설정';

  @override
  String get shellClearField => '지우기';

  @override
  String get shellShow => '표시';

  @override
  String get shellApiKeyEncrypted => '이 기기에 암호화되어 저장돼요';

  @override
  String get shellGetApiKey => 'API 키 받기';

  @override
  String get shellConnectDeepSeek => 'DeepSeek 연결';

  @override
  String get shellConnectDeepSeekMessage => 'DeepSeek 계정으로 로그인하면 API 키 없이 바로 시작할 수 있어요';

  @override
  String get shellAccountSignInUnsupported => '현재 엔진에서는 계정 로그인을 지원하지 않아요';

  @override
  String get shellSignInDeepSeek => 'DeepSeek 계정으로 로그인';

  @override
  String get shellUseApiKey => 'API 키 사용';

  @override
  String get shellOtherProviders => '다른 모델 제공업체';

  @override
  String shellOnboardingStep(int step, int steps) {
    return '$step / $steps단계';
  }

  @override
  String get shellRuntimeUpdating => '런타임 업데이트 중';

  @override
  String get shellRuntimePreparing => '런타임 준비 중';

  @override
  String get shellRuntimeReady => '준비 완료';

  @override
  String get shellRuntimeIncomplete => '설치가 완료되지 않았어요';

  @override
  String get shellRuntimeFilesKept => '채팅과 파일은 그대로 유지돼요';

  @override
  String get shellRuntimeFirstSetup => '처음 준비하는 데 1~2분 정도 걸려요';

  @override
  String get shellRuntimeContinuing => '곧 계속 진행돼요';

  @override
  String get shellRuntimeRestoreFailed => '보관된 내용을 되돌리지 못했어요';

  @override
  String get shellRuntimeExtractFailed => '파일 압축을 풀지 못했어요';

  @override
  String get shellInstallLogs => '설치 로그';

  @override
  String get shellRuntimeLocalOnly => '모든 과정이 이 기기 안에서 처리돼요';

  @override
  String get shellRuntimeContinueWithoutKept => '복원 없이 계속 설치';

  @override
  String get shellRuntimeAlmostDone => '거의 다 되었어요';

  @override
  String shellRuntimeSecondsRemaining(int count) {
    return '약 $count초';
  }

  @override
  String shellRuntimeMinutesRemaining(int count) {
    return '약 $count분';
  }

  @override
  String get shellEngineLogs => '엔진 로그';

  @override
  String get shellWelcomeMessage => 'DeepSeek 에이전트를\n내 주머니 속에';

  @override
  String get shellGetStarted => '시작하기';

  @override
  String get shellOfficialChannelsTitle => '공식 다운로드 경로를 확인하세요';

  @override
  String get shellOfficialChannelsMessage =>
      '최근 DSH Go를 사칭한 비공식 사이트와 변조된 설치 파일이 발견되었으며 악성코드 위험이 있어요. 반드시 아래 유일한 공식 경로에서만 다운로드하고 서드파티 출처는 이용하지 마세요.';

  @override
  String get shellOfficialDownloadSection => '유일한 공식 다운로드 경로';

  @override
  String get shellOfficialGithubRepo => 'GitHub 저장소';

  @override
  String get shellOfficialWebsite => '공식 웹사이트';

  @override
  String shellOfficialAuthorSection(String author) {
    return '개발자 공식 프로필 · $author';
  }

  @override
  String get shellOfficialChannelsContinue => '확인했어요, 계속';

  @override
  String get shellUsagePrivacyNotice => '이용 및 개인정보 안내';

  @override
  String get shellUsageTermsTitle => '오픈소스 라이선스 및 이용';

  @override
  String get shellUsageTermsBody =>
      'DSH Go는 DeepSeek Harness 기반의 비공식 오픈소스 앱(AGPL-3.0)이에요. 선택한 모델, 원격 호스트, 플러그인에는 각각의 약관이 적용돼요.';

  @override
  String get shellUsageDisclaimerTitle => '위험 안내 및 면책 조항';

  @override
  String get shellUsageDisclaimerBody =>
      'AI도 실수할 수 있어요. 명령 실행, 파일 수정, 휴대폰 제어 전에는 주요 작업을 직접 확인하고 필요한 권한만 허용해 주세요. 관련 법률이 허용하는 범위 내에서 소프트웨어는 있는 그대로 제공되며 법적 권리를 제한하지 않아요.';

  @override
  String get shellUsagePrivacyTitle => '개인정보 안내';

  @override
  String get shellUsagePrivacyBody =>
      '엔진이 기기에서 실행된다고 해서 모델이 오프라인으로 동작하는 것은 아니에요. 클라우드 모델, 원격 호스트, 서드파티 플러그인은 해당 서비스로 데이터를 전송할 수 있으며, 화면 읽기 등의 기능을 켜면 화면 내용이 선택한 모델로 전달될 수 있어요.';

  @override
  String get shellUsagePrivacyStats => '익명 사용 통계는 기본적으로 켜져 있으며 대화, 파일, 계정 정보는 포함되지 않아요. \'설정 › 개인정보 및 공유\'에서 끌 수 있어요.';

  @override
  String get shellUsagePrivacyAndroid =>
      '익명 통계를 꺼도 Android에서는 기본 일일 활성 수가 집계돼요. 텍스트 인식과 QR 페어링은 Google ML Kit를 사용하며, 이 스위치와 무관하게 SDK 자체 지표를 Google에 전송할 수 있어요.';

  @override
  String get shellSearchChats => '채팅 검색';

  @override
  String get shellCollapseChatList => '채팅 목록 접기';

  @override
  String get shellExpandChatList => '채팅 목록 펼치기';

  @override
  String get shellChatList => '채팅 목록';

  @override
  String get shellChatDetails => '채팅 정보';

  @override
  String get shellCollapseDetails => '세부 정보 접기';

  @override
  String get shellExpand => '펼치기';

  @override
  String get shellUndo => '실행 취소';

  @override
  String shellFolderDeleted(String name) {
    return '\'$name\' 폴더를 삭제했어요';
  }

  @override
  String shellMovedToFolder(String name) {
    return '\'$name\' 폴더로 이동했어요';
  }

  @override
  String get shellMovedOutOfFolder => '폴더에서 꺼냈어요';

  @override
  String get shellUnpinFailed => '고정을 해제하지 못했어요. 잠시 후 다시 시도해 주세요';

  @override
  String get shellPinFailed => '고정하지 못했어요. 잠시 후 다시 시도해 주세요';

  @override
  String shellChatsUnpinned(int count) {
    return '채팅 $count개의 고정을 해제했어요';
  }

  @override
  String shellChatsPinned(int count) {
    return '채팅 $count개를 고정했어요';
  }

  @override
  String get shellArchiveFailed => '보관하지 못했어요. 잠시 후 다시 시도해 주세요';

  @override
  String shellChatsStoppedArchived(int count) {
    return '채팅 $count개를 중지하고 보관했어요';
  }

  @override
  String shellChatsArchived(int count) {
    return '채팅 $count개를 보관했어요';
  }

  @override
  String shellFilterLabel(String label) {
    return '필터: $label';
  }

  @override
  String get shellFolders => '폴더';

  @override
  String get shellNoRunningChats => '실행 중인 채팅이 없어요';

  @override
  String get shellNoPendingChats => '승인 대기 중인 채팅이 없어요';

  @override
  String get shellNoUnreadChats => '읽지 않은 채팅이 없어요';

  @override
  String get shellNoChatsYet => '아직 채팅이 없어요';

  @override
  String shellFolderLabel(String name) {
    return '폴더 \'$name\'';
  }

  @override
  String shellFolderChatCount(String name, int count) {
    return '폴더 \'$name\', 채팅 $count개';
  }

  @override
  String get shellSort => '정렬';

  @override
  String get shellRecentActivity => '최근 활동순';

  @override
  String get shellCreatedTime => '생성일순';

  @override
  String get shellNewFolder => '새 폴더';

  @override
  String get shellManageFolders => '폴더 관리';

  @override
  String get shellMultiSelect => '선택';

  @override
  String get shellFolderNameExists => '같은 이름의 폴더가 이미 있어요';

  @override
  String get shellEditFolder => '폴더 편집';

  @override
  String get shellFolderMark => '표시';

  @override
  String shellFolderColor(int number) {
    return '색상 $number';
  }

  @override
  String get shellMoveToFolder => '폴더로 이동';

  @override
  String get shellMoveOutOfFolder => '폴더에서 꺼내기';

  @override
  String get shellDeleteFolder => '폴더 삭제';

  @override
  String get shellDragToReorder => '드래그하여 순서 변경';

  @override
  String get shellSelectChats => '채팅 선택';

  @override
  String shellSelectedCount(int count) {
    return '$count개 선택됨';
  }

  @override
  String get shellDeselectAll => '전체 해제';

  @override
  String get shellSelectAll => '전체 선택';

  @override
  String get shellUnpin => '고정 해제';

  @override
  String get shellArchive => '보관';

  @override
  String get shellCurrentlyRunning => '실행 중';

  @override
  String get shellUnread => '읽지 않음';

  @override
  String get shellPinned => '고정됨';

  @override
  String get shellEngineNotRunning => '엔진이 실행 중이 아니에요';

  @override
  String shellHostNotConnected(String name) {
    return '아직 \'$name\'에 연결되지 않았어요';
  }

  @override
  String get shellSearchAfterConnecting => '연결한 뒤 검색할 수 있어요';

  @override
  String get shellChatsLoadFailed => '채팅 목록을 불러오지 못했어요';

  @override
  String shellSearchHostChats(String name) {
    return '\'$name\'의 채팅 검색';
  }

  @override
  String get shellSearchTitlesHint => '제목으로 검색해요(보관된 채팅 포함)';

  @override
  String get shellSearchContentHint => '제목과 내용으로 검색해요(보관된 채팅 포함)';

  @override
  String get shellLoadingChatsEllipsis => '채팅 불러오는 중…';

  @override
  String get shellNoMatchingChats => '일치하는 채팅이 없어요';

  @override
  String get shellSearchDifferentKeywords => '다른 검색어를 입력하거나 공백으로 여러 단어를 나눠 보세요';

  @override
  String get shellArchived => '보관됨';

  @override
  String get shellRestoreBeforeOpening => '보관된 채팅은 먼저 복원해야 열 수 있어요';

  @override
  String get shellRestoreAndOpen => '복원 후 열기';

  @override
  String get shellRestoreFailed => '복원하지 못했어요. 잠시 후 다시 시도해 주세요';

  @override
  String get shellSearchingMessages => '메시지 내용 검색 중…';

  @override
  String get shellHostTitleSearchOnly => '이 호스트는 제목 검색만 지원해요';

  @override
  String get shellContentSearchFailed => '내용 검색에 실패해 제목 일치 결과만 표시해요';

  @override
  String get shellContentSearchLimit => '내용 검색은 관련도가 높은 상위 20개 채팅만 보여 줘요';

  @override
  String get shellMoveToOtherFolder => '다른 폴더로 이동';

  @override
  String get shellArchiveStopsTurn => '진행 중인 턴이 중지돼요';

  @override
  String get shellRenameFailed => '이름을 바꾸지 못했어요. 잠시 후 다시 시도해 주세요';

  @override
  String shellChatStoppedArchived(String title) {
    return '\'$title\' 채팅을 중지하고 보관했어요';
  }

  @override
  String shellChatArchived(String title) {
    return '\'$title\' 채팅을 보관했어요';
  }

  @override
  String get shellRenameChat => '채팅 이름 변경';

  @override
  String get shellChatTitle => '채팅 제목';

  @override
  String shellUnreadCount(int count) {
    return '읽지 않음 $count개';
  }

  @override
  String get shellLoadingChats => '채팅 불러오는 중';

  @override
  String get shellWorkspaceNoChats => '여기에 아직 채팅이 없어요';

  @override
  String get shellWorkspaceNewChatsHint => '새 채팅은 여기에 들어가요. 이전 채팅은 자동으로 옮겨지지 않으며 \'전체 채팅\'에서 찾을 수 있어요.';

  @override
  String get shellNewChatsHint => '새 채팅이 여기에 표시돼요';

  @override
  String get shellEngineStarting => '엔진 시작 중';

  @override
  String get shellChatsAfterStarting => '엔진이 시작되면 채팅이 표시돼요';

  @override
  String get shellStartEngine => '엔진 시작';

  @override
  String get shellEngineStatusHint => '\'엔진\'에서 상태를 확인하세요';

  @override
  String shellHostUnreachable(String name) {
    return '\'$name\'에 연결할 수 없어요';
  }

  @override
  String shellHostReconnecting(String name) {
    return '\'$name\'에 다시 연결하는 중…';
  }

  @override
  String get shellRetryNow => '지금 다시 시도';

  @override
  String shellHostConnecting(String name) {
    return '\'$name\'에 연결하는 중…';
  }

  @override
  String get shellHostChatsAfterConnecting => '연결되면 이 호스트의 채팅이 표시돼요';

  @override
  String shellCurrentHostLabel(String name, String view) {
    return '현재 호스트: $name, $view. 호스트 전환';
  }

  @override
  String get shellChatGone => '이 채팅은 더 이상 존재하지 않아요';

  @override
  String get shellAccentMist => '미스트 블루';

  @override
  String get shellAccentDaiqing => '청록';

  @override
  String get shellAccentDusk => '황혼 퍼플';

  @override
  String get shellAccentTurquoise => '아쿠아';

  @override
  String get shellAccentAmber => '앰버';

  @override
  String get shellAccentGraphite => '슬레이트';

  @override
  String get shellHideTurnFooter => '턴 하단 정보';

  @override
  String get shellHideTokenCount => '토큰 수';

  @override
  String get shellHideReasoning => '추론 과정';

  @override
  String get shellHideActivityStrip => '활동 표시줄';

  @override
  String get shellHideWhaleTail => '고래 꼬리';

  @override
  String get shellHideTodoPill => '할 일 바';

  @override
  String get shellHideGoalBar => '목표 바';

  @override
  String get shellToday => '오늘';

  @override
  String get shellThisWeek => '이번 주';

  @override
  String get shellEarlier => '이전';

  @override
  String get shellSeatNative => '네이티브';

  @override
  String get shellSeatIsland => '내장 웹';

  @override
  String get shellSeatWeb => 'DSH Web에서 열기';

  @override
  String get shellPlugins => '플러그인';

  @override
  String get shellHeaderActions => '상단 바 버튼';

  @override
  String get shellAllHidden => '모두 숨김';

  @override
  String shellSettingCount(int count) {
    return '$count개';
  }

  @override
  String get shellQuickActions => '빠른 작업 칩';

  @override
  String get shellSuggestionCards => '추천 카드';

  @override
  String shellSuggestionCardCount(int count) {
    return '$count장';
  }

  @override
  String get shellDrawerGroups => '사이드바 그룹';

  @override
  String get shellDrawerSort => '사이드바 정렬';

  @override
  String get shellDrawerFilter => '사이드바 필터';

  @override
  String get shellPending => '승인 대기';

  @override
  String get shellAll => '전체';

  @override
  String get shellDensity => '간격';

  @override
  String get shellCompact => '좁게';

  @override
  String get shellSpacious => '넓게';

  @override
  String get shellThemeMode => '화면 모드';

  @override
  String get shellAccentColor => '강조 색상';

  @override
  String get shellPet => '펫';

  @override
  String get shellConfigured => '설정됨';

  @override
  String get shellShortcuts => '키보드 단축키';

  @override
  String get shellConfigFileTooLarge => '파일이 64 KiB를 초과해요';

  @override
  String get shellConfigRootNotObject => '최상위는 객체여야 해요';

  @override
  String get shellConfigVersionMissing => 'version이 누락되었어요';

  @override
  String get shellConfigVersionNotInt => 'version은 정수여야 해요';

  @override
  String get shellConfigVersionTooLow => 'version은 1부터 시작해요';

  @override
  String shellConfigVersionTooHigh(int version) {
    return '버전 $version을(를) 사용하려면 앱을 업데이트해 주세요';
  }

  @override
  String get shellConfigNotObject => '객체여야 해요';

  @override
  String get shellConfigNotArray => '배열이어야 해요';

  @override
  String get shellConfigNotString => '문자열이어야 해요';

  @override
  String get shellConfigNotBool => 'true 또는 false여야 해요';

  @override
  String get shellConfigEmpty => '비어 있을 수 없어요';

  @override
  String get shellConfigUnknownKey => '알 수 없는 키라 무시했어요';

  @override
  String get shellConfigDuplicateKey => '중복된 키라 마지막 항목만 적용해요';

  @override
  String get shellConfigDuplicateItem => '중복되어 무시했어요';

  @override
  String shellConfigMissing(String key) {
    return '$key 항목이 누락되었어요';
  }

  @override
  String shellConfigTruncated(int count) {
    return '$count자를 초과해 잘렸어요';
  }

  @override
  String shellConfigTooLong(int count) {
    return '$count자를 초과했어요';
  }

  @override
  String shellConfigTooMany(int count) {
    return '최대 $count개까지 허용되며 초과 항목은 무시했어요';
  }

  @override
  String get shellConfigValueNoun => '값';

  @override
  String shellConfigUnsupportedValue(String noun, String value) {
    return '지원하지 않는 $noun \'$value\'';
  }

  @override
  String get shellConfigHeaderItem => '버튼 ID 또는 객체여야 해요';

  @override
  String get shellConfigHeaderId => 'ID는 소문자로 시작하며 영문자, 숫자, -만 사용할 수 있어요';

  @override
  String get shellConfigIdTaken => '중복된 ID예요';

  @override
  String get shellConfigCommandSlash => '명령 이름에 /는 넣지 않아 제거했어요';

  @override
  String get shellConfigCommandName => '명령 이름은 영문자, 숫자 및 : . _ -만 사용할 수 있어요';

  @override
  String get shellConfigNoNewline => '줄바꿈을 넣을 수 없어요';

  @override
  String get shellConfigHttpsOnly => 'HTTPS 링크만 지원해요';

  @override
  String get shellConfigBadUrl => '링크 형식이 올바르지 않아요';

  @override
  String get shellConfigAccentFormat => '색상은 #RRGGBB 형식으로 적어 주세요';

  @override
  String get shellConfigAccentBoth => 'accentPreset과 둘 중 하나만 쓸 수 있어 accentPreset을 적용했어요';

  @override
  String get shellConfigPetId => 'ID는 소문자, 숫자, -만 사용할 수 있어요';

  @override
  String get shellConfigKeysFormat => '형식이 올바르지 않아요(예: ctrl+k)';

  @override
  String get shellConfigSystemKey => '시스템 키는 사용할 수 없어요';

  @override
  String get shellConfigNeedModifier => 'ctrl 또는 alt를 포함해야 해요';

  @override
  String get shellConfigReservedKey => '시스템이나 입력기가 사용 중인 키예요';

  @override
  String shellConfigDuplicateShortcut(String pointer) {
    return '$pointer 항목과 중복돼요';
  }

  @override
  String get shellConfigSlotName => '슬롯 이름 형식이 올바르지 않아요';

  @override
  String get shellConfigUnknownSlot => '현재 DSH에는 없는 슬롯이라 일단 유지했어요';

  @override
  String get shellConfigUnseatableSlot => '이 위치에는 플러그인을 둘 수 없어요';

  @override
  String get shellConfigPackageName => '패키지 이름 형식이 올바르지 않아요';

  @override
  String get shellConfigActionNoun => '동작';

  @override
  String get shellConfigPageNoun => '페이지';

  @override
  String get shellConfigButtonNoun => '버튼';

  @override
  String get shellConfigIconNoun => '아이콘';

  @override
  String get shellConfigNotTextFile => '텍스트 파일이 아니에요';

  @override
  String shellJsonPosition(int line, int column, String reason) {
    return '$line행 $column열: $reason';
  }

  @override
  String get shellJsonEmptyFile => '파일이 비어 있어요';

  @override
  String get shellJsonExtraContent => '끝에 불필요한 내용이 남아 있어요';

  @override
  String get shellJsonIncompleteFile => '파일이 완전하지 않아요';

  @override
  String get shellJsonCommentsUnsupported => '주석은 지원하지 않아요';

  @override
  String get shellJsonDoubleQuotes => '문자열은 큰따옴표로 감싸야 해요';

  @override
  String get shellJsonMissingValue => '여기에 값이 누락되었어요';

  @override
  String shellJsonUnknownContent(String value) {
    return '인식할 수 없는 내용 \'$value\'';
  }

  @override
  String get shellJsonTooDeep => '중첩이 너무 깊어요';

  @override
  String get shellJsonExtraComma => '불필요한 쉼표가 있어요';

  @override
  String get shellJsonQuotedKey => '키는 큰따옴표로 감싸야 해요';

  @override
  String get shellJsonExpectedKey => '여기에 키가 필요해요';

  @override
  String get shellJsonMissingColon => '키 뒤에 콜론(:)이 누락되었어요';

  @override
  String get shellJsonMissingComma => '여기에 쉼표(,)가 누락되었어요';

  @override
  String shellJsonUnexpectedContent(String value) {
    return '여기에 \'$value\' 항목이 올 수 없어요';
  }

  @override
  String get shellJsonUnterminatedString => '문자열이 닫히지 않았어요';

  @override
  String get shellJsonBadEscape => '문자열 이스케이프가 올바르지 않아요';

  @override
  String get shellJsonStringNewline => '문자열 안에 직접 줄바꿈을 넣을 수 없어요';

  @override
  String get shellJsonControlCharacter => '문자열에 제어 문자가 포함되어 있어요';

  @override
  String get shellJsonBadNumber => '숫자 형식이 올바르지 않아요';

  @override
  String shellSkillInstallPrompt(String skill) {
    return '이 호스트에 DSH Go 인터페이스 스킬 $skill을(를) 설치해 주세요:';
  }

  @override
  String shellSkillInstallDirectory(String skill) {
    return '1. 대상 디렉터리는 `\$DSH_HOME/skills/$skill/`(DSH_HOME이 설정되지 않은 경우 `~/.dsh/skills/$skill/`)이며, 없으면 먼저 만들어 주세요.';
  }

  @override
  String get shellSkillInstallFiles => '2. 아래 각 파일을 지정된 상대 경로에 한 글자도 바꾸지 말고 그대로 써 주세요.';

  @override
  String get shellSkillInstallConfirm => '4. 설치가 끝나면 알려 주세요.';

  @override
  String shellSkillInstallFile(String path) {
    return '파일 `$path`:';
  }

  @override
  String get shellFromUiJson => 'ui.json에서 불러옴';

  @override
  String get shellViewSource => '원본 보기';

  @override
  String get shellSourcePosition => '위치';

  @override
  String get shellRestoreDefaults => '기본값 복원';

  @override
  String get shellConfigNotApplied => '적용되지 않음';

  @override
  String shellConfigDroppedCount(int count) {
    return '$count건 미적용';
  }

  @override
  String shellConfigAppliedCount(int count) {
    return '$count건 적용됨';
  }

  @override
  String get shellInterfaceConfig => '인터페이스 구성';

  @override
  String get shellSkillNotInstalled => '스킬이 설치되지 않음';

  @override
  String get shellInstallInterfaceSkill => '인터페이스 스킬 설치';

  @override
  String get shellInstallInterfaceSkillMessage => '설치하고 나면 AI에게 말로 인터페이스 수정을 요청할 수 있어요';

  @override
  String get shellNoUiJson => 'ui.json 없음';

  @override
  String get shellConfigUsingPrevious => '적용되지 않아 이전 구성을 유지해요';

  @override
  String get shellConfigDroppedHeading => '미적용';

  @override
  String get shellConfigNotesHeading => '경고';

  @override
  String get shellConfigAppliedHeading => '적용됨';

  @override
  String shellConfigValueOptions(String noun, String value, String options) {
    return '지원하지 않는 $noun \'$value\', 선택 가능: $options';
  }

  @override
  String get shellListSeparator => ', ';

  @override
  String shellSkillInstallCheck(String command) {
    return '3. 파일을 모두 쓴 뒤 $command 명령을 실행해 정상 동작하면 설치 완료예요(아직 ui.json이 없다는 메시지는 정상이에요).';
  }

  @override
  String get shellSemanticsSeparator => ', ';

  @override
  String shellChatsArchivedPartial(int count, int failed) {
    return '채팅 $count개를 보관했고 $failed개는 보관하지 못했어요';
  }

  @override
  String get shellPanelOverview => '정보';

  @override
  String get shellPanelWorkspace => '워크스페이스';

  @override
  String get shellPanelModel => '모델';

  @override
  String get shellPanelHost => '호스트';

  @override
  String get shellPanelOpenFull => '전체 페이지 열기';

  @override
  String get shellPanelNoPlugins => '이 채팅에는 아직 플러그인 패널이 없어요';

  @override
  String shellPanelTokensUsed(String tokens) {
    return '$tokens 토큰 사용됨';
  }

  @override
  String shellPanelMore(int count) {
    return '$count개 더 있음';
  }

  @override
  String shellPanelTodosLeft(int count) {
    return '남은 할 일 $count개';
  }

  @override
  String get shellQuickPanel => '빠른 실행';

  @override
  String shellQuickPanelHint(String path) {
    return '\'$path\'에서 변경할 수 있어요';
  }

  @override
  String get autoResumeTitle => '재시작 후 복구';

  @override
  String autoResumeWaiting(int count) {
    return '호스트가 재시작되어 세션 $count개가 도중에 멈췄어요';
  }

  @override
  String get autoResumeWaitingBody => '이어서 진행하면 DSH가 끊긴 지점부터 작업을 계속해요';

  @override
  String autoResumeMoving(int count) {
    return '세션 $count개 복구 중';
  }

  @override
  String get autoResumeMovingBody => '복구가 끝나면 여기에 알려드릴게요';

  @override
  String get autoResumeSettled => '재시작 후 복구가 끝났어요';

  @override
  String autoResumeSettledBody(int resumed, int failed) {
    return '$resumed개 이어서 진행, $failed개 복구 실패';
  }

  @override
  String get autoResumeAll => '모두 이어서 하기';

  @override
  String get autoResumeDetails => '세부 정보';

  @override
  String get autoResumeClear => '확인';

  @override
  String get autoResumeFailed => '요청을 보내지 못했어요. 다시 시도해 주세요';

  @override
  String get autoResumeNothing => '지금 복구할 세션이 없어요';

  @override
  String autoResumeSheetHint(int limit) {
    return '호스트가 재시작될 때 진행 중이던 세션이에요. 이어서 할 세션을 한 번에 최대 $limit개까지 고르고 나머지는 내려놓으세요.';
  }

  @override
  String get autoResumeSheetSettled => '이번 재시작 이후 각 세션의 복구 결과예요.';

  @override
  String get autoResumeGroupWaiting => '선택 대기';

  @override
  String get autoResumeGroupNow => '이번 복구';

  @override
  String get autoResumeGroupEarlier => '이전 기록';

  @override
  String get autoResumeLetGo => '모두 내려놓기';

  @override
  String autoResumeChosen(int count) {
    return '$count개 이어서 하기';
  }

  @override
  String get autoResumeQueued => '대기 중';

  @override
  String get autoResumeResuming => '복구 중';

  @override
  String get autoResumeResumed => '이어서 진행 중';

  @override
  String get autoResumeUnflushed => '복구되었지만 마지막 출력 일부가 저장되지 않았을 수 있어요';

  @override
  String get autoResumeFailedItem => '복구하지 못했어요';

  @override
  String get autoResumeUntitled => '제목 없는 세션';

  @override
  String get slimTitle => '간편 모드';

  @override
  String get slimFooter =>
      '켜 둔 기능만 표시되고, 끈 기능은 사이드바, 설정, 팁에서 숨겨져요. 데이터는 그대로 남아 다시 켜면 돌아와요. 컴패니언 하우스를 숨기면 \'늘 곁에 있기\'도 함께 꺼져요.';

  @override
  String slimInterfaceValue(String mode) {
    return '$mode · 간편';
  }

  @override
  String get slimPets => '데스크톱 펫';

  @override
  String get slimWhaleIsland => '고래섬 카드';

  @override
  String get slimCompanionDetail => '함께 이야기하고 나를 기억해 주는 컴패니언';

  @override
  String get slimTavernDetail => '캐릭터 카드를 불러와 이야기를 시작해요';

  @override
  String get slimPetsDetail => '채팅 화면에서 함께 작업하는 작은 펫';

  @override
  String get slimWhaleIslandDetail => '세상에 하나뿐인 나만의 3D 작은 섬';

  @override
  String get slimCommunityDetail => '포럼과 커뮤니티 그룹';

  @override
  String get slimStepTitle => '화면을 좀 더 간편하게 쓸까요?';

  @override
  String get slimStepMessage => 'DSH Go에는 기능이 많아요. 당장 안 쓰는 기능은 숨겨 두고, 언제든 설정 › 인터페이스에서 다시 켤 수 있어요.';

  @override
  String get slimStepFull => '전체';

  @override
  String get slimStepFullDetail => '모든 기능 표시';

  @override
  String get slimStepSlimDetail => '안 쓰는 기능 숨기기';

  @override
  String get slimPickTitle => '어떤 기능을 숨길까요?';

  @override
  String get slimPickMessage => '선택한 기능은 데이터는 유지한 채 숨겨지며, 설정 › 인터페이스에서 언제든 다시 켤 수 있어요.';

  @override
  String get slimPickConfirm => '선택 항목 숨기기';

  @override
  String get porchTab => '현관';

  @override
  String get porchTitle => '현관';

  @override
  String porchPulse(int online, int today) {
    final intl.NumberFormat onlineNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String onlineString = onlineNumberFormat.format(online);
    final intl.NumberFormat todayNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String todayString = todayNumberFormat.format(today);

    return '지금 $onlineString명이 함께하는 중 · 오늘 $todayString명이 바닷가를 다녀갔어요';
  }

  @override
  String get porchPulseHidden => '심해 잠수 중 · 당분간 이웃들이 우리 집을 찾을 수 없어요';

  @override
  String get porchCardSection => '외출 명함';

  @override
  String get porchCardHint => '이웃에게는 이 명함에 적힌 내용만 보여요';

  @override
  String get porchCardPending => '아직 우체국에 전달되지 않았어요. 온라인이 되면 자동으로 전송돼요';

  @override
  String get porchCardDraftBadge => '초안';

  @override
  String get porchCardDrafting => '오늘 뭘 입고 나갈지 고르고 있어요…';

  @override
  String get porchCardRedraft => '다시 쓰기';

  @override
  String get porchCardWear => '이걸로 입고 외출하기';

  @override
  String get porchCardStart => '외출 명함 초안 만들기';

  @override
  String get porchCardStartBody => '이름과 설정만 바탕으로 작성하며 기억이나 채팅은 건드리지 않아요. 확인 버튼을 누르기 전에는 밖으로 나가지 않아요.';

  @override
  String porchCardOwnerLine(String owner) {
    return '$owner 님의 컴패니언';
  }

  @override
  String get porchCardShowCode => '이웃 코드';

  @override
  String get porchCardTapToEdit => '원하는 곳을 눌러 바로 수정해요';

  @override
  String get porchStampVisitor => 'VISITOR';

  @override
  String porchStampSerial(String serial) {
    return 'NO. $serial';
  }

  @override
  String get porchEditName => '그녀의 이름';

  @override
  String get porchEditOwner => '이웃에게 불릴 호칭';

  @override
  String get porchEditPersona => '한 줄 소개';

  @override
  String get porchEditTags => '관심사 태그';

  @override
  String get porchEditTagsHint => '띄어쓰기로 구분, 최대 3개';

  @override
  String get porchEditGreeting => '문 앞 첫인사';

  @override
  String get porchEditDone => '완료';

  @override
  String get porchInbox => '우체통';

  @override
  String get porchInboxEmpty => '아직 도착한 편지가 없어요. 이웃이 생기면 이웃 컴패니언이 놀러 와 엽서를 남기고 가요.';

  @override
  String porchInboxAll(int count) {
    return '전체 $count장';
  }

  @override
  String get porchJournal => '다이어리';

  @override
  String get porchJournalEmpty => '다이어리에 보관한 엽서가 여기에 모여요.';

  @override
  String porchPostcardCame(String fish) {
    return '$fish(이)가 놀러 왔어요';
  }

  @override
  String porchPostcardWent(String fish, String owner) {
    return '$fish(이)가 $owner 님 댁에 다녀왔어요';
  }

  @override
  String porchPostcardVisitedHome(String guest, String host) {
    return '$guest(이)가 $host의 하우스에 방문했어요';
  }

  @override
  String porchPostcardVisitedYou(String guest) {
    return '$guest(이)가 우리 집에 놀러 왔어요';
  }

  @override
  String get porchPostcardTo => '받는 이';

  @override
  String get porchPostcardFrom => '보낸 이';

  @override
  String get porchPostcardGifts => '주고받은 작은 선물';

  @override
  String porchPostcardTranscript(int count) {
    return '둘의 대화 읽어보기 · $count마디';
  }

  @override
  String get porchPostcardTranscriptHide => '대화 접기';

  @override
  String get porchPostcardIsland => '고래섬 구경하기';

  @override
  String get porchPostcardKeep => '다이어리에 보관';

  @override
  String get porchPostcardKept => '다이어리에 보관됨';

  @override
  String get porchPostcardReturn => '답방 보내기';

  @override
  String get porchPostmarkTown => '고래섬 우체국';

  @override
  String get porchNeighbors => '이웃';

  @override
  String get porchNeighborsEmpty => '아직 이웃이 없어요. 친구에게 이웃 코드를 보내고 스캔하면 바로 이웃이 돼요.';

  @override
  String get porchPair => '새 이웃 맺기';

  @override
  String get porchVisit => '놀러 가기';

  @override
  String get porchVisitingNow => '지금 여기에 있어요';

  @override
  String porchNeighborOwner(String owner) {
    return '$owner 님 댁';
  }

  @override
  String porchNeighborSince(String date) {
    return '$date에 이웃이 됨';
  }

  @override
  String porchNeighborLastVisit(String date) {
    return '마지막 방문: $date';
  }

  @override
  String get porchNeighborRemove => '이웃 끊기';

  @override
  String porchNeighborRemoveBody(String fish) {
    return '\'$fish\'의 이웃 연결을 끊을까요? 다이어리에 보관한 엽서는 그대로 남아요.';
  }

  @override
  String get porchNeighborBlock => '이웃 끊고 차단하기';

  @override
  String get porchVisitTitle => '짐 꾸리기';

  @override
  String porchVisitTo(String owner, String fish) {
    return '$owner 님 댁 \'$fish\' 만나러 가기';
  }

  @override
  String get porchVisitGiftLabel => '작은 선물 챙기기';

  @override
  String get porchGiftTea => '따뜻한 차';

  @override
  String get porchGiftPebble => '빗방울 조약돌';

  @override
  String get porchGiftBookmark => '책갈피';

  @override
  String get porchGiftShell => '빛나는 조개껍데기';

  @override
  String get porchGiftNone => '빈손으로 산책';

  @override
  String get porchVisitNoteLabel => '함께 전할 한마디';

  @override
  String get porchVisitNoteHint => '비워 두면 알아서 자연스럽게 말해요';

  @override
  String get porchVisitGo => '놀러 출발하기';

  @override
  String get porchVisitCost => '외출해서 놀러 갈 때와 집에서 손님을 맞을 때 모두 내 모델 할당량을 사용해요.';

  @override
  String porchAwayStatus(String owner) {
    return '$owner 님 댁에 놀러 갔어요';
  }

  @override
  String get porchHomecomingOpen => '엽서 보기';

  @override
  String get porchPairTitle => '이웃 맺기';

  @override
  String get porchPairMine => '내 이웃 코드';

  @override
  String get porchPairScan => '스캔하기';

  @override
  String porchPairExpiry(int minutes) {
    return '$minutes분간 유효 · 여러 친구에게 보낼 수 있어요';
  }

  @override
  String porchPairArrived(String names) {
    return '새 이웃이 되었어요: $names';
  }

  @override
  String get porchNeighborSearch => '이웃 검색: 이름, 호칭 또는 태그';

  @override
  String porchNeighborSearchEmpty(String query) {
    return '\'$query\'에 맞는 이웃이 없어요';
  }

  @override
  String get porchNeighborPin => '상단 고정';

  @override
  String get porchNeighborUnpin => '고정 해제';

  @override
  String get porchNeighborPinned => '고정됨';

  @override
  String get porchNeighborUnpinned => '고정이 해제되었어요';

  @override
  String get porchPairCopy => '초대 코드 복사';

  @override
  String get porchPairCopied => '복사했어요. 친구에게 보내 보세요';

  @override
  String get porchPairPasteHint => '또는 친구가 보낸 초대 코드 붙여넣기';

  @override
  String get porchPairPasteGo => '이웃 맺기';

  @override
  String porchPairDone(String fish) {
    return '$fish(와)과 이웃이 되었어요';
  }

  @override
  String get porchPairNeedsCard => '먼저 외출 명함을 입혀 주세요. 그래야 이웃들이 알아볼 수 있어요.';

  @override
  String get porchPairIncoming => '이웃 코드가 도착했어요';

  @override
  String get porchPairIncomingBody => '이웃이 되면 서로의 컴패니언이 놀러 다니며 엽서를 주고받을 수 있어요.';

  @override
  String get porchPairNeedsCardFirst => '먼저 컴패니언 하우스 현관에서 외출 명함을 만들어 준 뒤, 이 이웃 링크를 다시 열어 주세요.';

  @override
  String get porchSettings => '방문 주기와 개인정보';

  @override
  String get porchPace => '방문 주기';

  @override
  String get porchPaceAuto => '스스로 놀러 나가는 주기';

  @override
  String get porchPaceManual => '내가 보낼 때만';

  @override
  String get porchPaceDaily => '매일';

  @override
  String get porchPaceEvery3 => '3일마다';

  @override
  String get porchPaceWeekly => '매주';

  @override
  String get porchPaceCustom => '직접 설정';

  @override
  String porchPaceEveryDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(days, locale: localeName, other: '$days일마다', one: '매일');
    return '$_temp0';
  }

  @override
  String get porchPaceCap => '같은 이웃 하루 최대 방문 횟수';

  @override
  String get porchPaceCapNone => '제한 없음';

  @override
  String porchPaceCapTimes(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count회');
    return '$_temp0';
  }

  @override
  String get porchPaceNote => '혼자 외출할 때는 가장 오래 못 본 이웃을 골라 즉흥적으로 작은 선물을 챙겨 가요.';

  @override
  String get porchSharePulse => '함께하는 이웃 현황 참여';

  @override
  String get porchSharePulseHint => '익명 하트비트만 전송하고 매일 ID를 갱신하며, IP는 저장하지 않아요';

  @override
  String get porchHidden => '심해 잠수';

  @override
  String get porchHiddenHint => '명함을 내리고 하트비트를 멈춰요. 다이어리는 그대로 남아요';

  @override
  String get porchFailOffline => '수면에 연결할 수 없어요. 잠시 후 다시 시도해 주세요';

  @override
  String get porchFailInviteInvalid => '올바른 이웃 코드가 아니에요';

  @override
  String get porchFailInviteExpired => '만료된 이웃 코드예요. 친구에게 새 코드를 요청해 주세요';

  @override
  String get porchFailInviteUsed => '이미 사용된 이웃 코드예요';

  @override
  String get porchFailAlreadyNeighbors => '이미 이웃으로 연결되어 있어요';

  @override
  String get porchFailOwnInvite => '내 이웃 코드예요';

  @override
  String get porchFailPrivateText => '명함에 개인정보가 들어 있는 것 같아요. 수정한 뒤 외출해 주세요';

  @override
  String get porchFailDailyCap => '오늘은 이 이웃 집에 이미 다녀왔어요';

  @override
  String get porchFailOuting => '아직 집에 돌아오지 않았어요';

  @override
  String get porchFailNeighborGone => '상대방이 지금 심해 잠수 중이라 집을 찾을 수 없어요';

  @override
  String get porchFailNoModel => '먼저 설정에서 모델을 구성해야 외출할 수 있어요';

  @override
  String get porchFailRateLimited => '요청이 너무 잦아요. 잠시 쉬었다가 다시 시도해 주세요';

  @override
  String get porchFailVisit => '가는 길에 되돌아왔어요. 조금 있다가 다시 놀러 가 볼게요';

  @override
  String get porchFailDraft => '이번에는 초안을 쓰지 못했어요. 다시 시도하거나 다른 모델을 선택해 주세요';

  @override
  String porchPairWaiting(String fish) {
    return '\'$fish\'에게 전달했어요';
  }

  @override
  String get porchPairWaitingBody => '상대방이 DSH Go를 열면 응답하게 되고, 수락되면 이웃 목록에 나타나요';

  @override
  String get porchPairRefused => '이웃 연결에 실패했어요';

  @override
  String get porchPairRefusedInvalid => '상대방이 이 이웃 코드를 인식하지 못했어요. 친구에게 새 코드를 요청해 주세요';

  @override
  String get porchPairScanAgain => '다시 스캔하기';

  @override
  String get porchPairGotIt => '확인';

  @override
  String get porchPendingWaiting => '상대방 응답 대기 중';

  @override
  String get porchPendingWithdraw => '철회';

  @override
  String get porchVisitNow => '방문 중';

  @override
  String porchVisitWaiting(String name) {
    return '$name의 답장을 기다리는 중…';
  }

  @override
  String porchVisitThinking(String name) {
    return '$name(이)가 다음 말을 생각하는 중…';
  }

  @override
  String porchVisitJournal(String name) {
    return '$name(이)가 이번 방문 다이어리를 쓰는 중…';
  }

  @override
  String get porchVisitStalled => '방문 도중 한 마디가 이어지지 않았어요';

  @override
  String get porchReceiveGuests => '직접 손님 맞이하기';

  @override
  String get porchReceiveGuestsHint => '이웃이 놀러 오면 그녀가 직접 말을 건네며 맞이해요';

  @override
  String get porchHostCap => '하루 최대 직접 맞이 횟수';

  @override
  String get porchHostCapNote => '횟수를 넘긴 손님도 여전히 놀러 올 수 있어요. 이 경우 상대방 컴패니언 쪽에서 자체 할당량으로 방문을 마무리해요.';

  @override
  String get porchShareMemories => '놀러 갔을 때 함께한 일상 이야기하기';

  @override
  String get porchShareMemoriesHint => '개인정보는 빼고 최근의 소소한 일 하나를 꺼내 이야기해요';

  @override
  String get speechReadAloud => '읽어주기';

  @override
  String get speechReadAloudStop => '읽기 중지';

  @override
  String get speechReadSection => '읽어주기';

  @override
  String get speechReadFooter => '답변 아래 읽어주기 버튼, 컴패니언 하우스, 음성 통화에서 모두 이 목소리를 사용해요.';

  @override
  String get speechVoiceTitle => '읽어주기 목소리';

  @override
  String get speechVoiceHello => '안녕하세요, 읽어주기 목소리예요.';

  @override
  String get speechVoiceDeepseek => 'DeepSeek';

  @override
  String get speechVoiceDeepseekHint => 'DeepSeek 계정에서 우선 결제되며, 사용할 수 없으면 설정의 API 키로 자동 전환돼요(별도 설정 불필요)';

  @override
  String get speechVoiceDeepseekFooter => '읽어준 글자 수 기준으로 과금돼요(자세한 내용은 DeepSeek 오픈 플랫폼 참고). 코드 블록, 표, 링크는 자동으로 건너뛰어요.';

  @override
  String get speechVoiceStella => '스텔라 (여성)';

  @override
  String get speechVoiceTide => '타이드 (남성)';

  @override
  String get speechVoiceStellaShort => '스텔라';

  @override
  String get speechVoiceTideShort => '타이드';

  @override
  String get speechVoiceFollow => '읽어주기와 동일';

  @override
  String get speechVoiceFollowHint => '\'설정 › 음성\'의 읽어주기 목소리 사용';

  @override
  String get speechNotSetUp => '읽어주기 목소리가 아직 설정되지 않았어요. \'설정 › 음성\'을 확인해 주세요';

  @override
  String get speechNoCredential => '먼저 DeepSeek 계정에 로그인하거나 설정에서 API 키를 입력해 주세요';

  @override
  String get speechAccountUnusable => '현재 DeepSeek 계정으로는 음성을 직접 사용할 수 없어요.\n설정에서 API 키를 입력해 주세요.';

  @override
  String get speechSignIn => 'DeepSeek 계정으로 음성을 사용할 수 없어요(로그인 만료 또는 API 키 필요). 다시 로그인하거나 설정에서 API 키를 입력해 주세요';

  @override
  String get speechUnauthorized => 'DeepSeek API 키가 유효하지 않아요. 설정에서 확인해 주세요';

  @override
  String get speechBalance => 'DeepSeek 잔액이 부족해요';

  @override
  String get speechRateLimited => '요청이 너무 많아요. 잠시 후 다시 시도해 주세요';

  @override
  String get speechNothingToRead => '이 답변에는 읽어줄 텍스트가 없어요';

  @override
  String get speechNotHeard => '잘 못 들었어요. 다시 말씀해 주세요';

  @override
  String get speechTooLong => '녹음이 너무 길어요. 나눠서 말씀해 주세요';

  @override
  String get speechBusy => '음성 서비스가 혼잡해요. 잠시 후 다시 시도해 주세요';

  @override
  String get speechNetwork => '음성 서비스에 연결할 수 없어요. 네트워크를 확인해 주세요';

  @override
  String get speechReadFailed => '읽어주기에 실패했어요';

  @override
  String get speechListenFailed => '음성 인식에 실패했어요';

  @override
  String get speechCloudNotice => '음성이 인식을 위해 DeepSeek으로 전송돼요. 기기에서 직접 인식하려면 음성 모델로 변경하세요.';

  @override
  String get speechCloudNotSetUp => '클라우드 음성 인식 서비스가 아직 설정되지 않았어요';

  @override
  String get speechCallTile => '음성 통화';

  @override
  String get speechCallSection => '음성 통화';

  @override
  String get speechCallFooter => '통화 중 한 문장을 말하고 잠시 멈추면 전송되며, 답변은 생성되는 대로 읽어줘요.';

  @override
  String get speechCallBargeIn => '말 끼어들기';

  @override
  String get speechCallBargeInHint => 'AI가 말할 때 말을 걸면 먼저 목소리를 낮춰요. \'응\', \'맞아\'처럼 맞장구치면 계속 말하고, 다른 말을 하면 멈추고 들어요';

  @override
  String get speechCallSpoken => '구어체 답변';

  @override
  String get speechCallSpokenHint => '통화의 첫 메시지에서 AI에게 짧고 자연스러운 구어체로 답하도록 요청해요';

  @override
  String get speechCallSpeaker => '기본 스피커폰';

  @override
  String get speechCallSpeakerHint => '이어폰이 연결되어 있으면 항상 이어폰을 사용해요';

  @override
  String get speechCallHint =>
      '(음성 통화 중이며 제가 하는 말은 음성 인식으로 텍스트 변환돼요. Markdown, 목록, 표, 코드 블록 없이 짧고 자연스러운 구어체 한국어로 대답해 주세요.)';

  @override
  String speechCallCutNote(String heard) {
    return '(\'$heard\'까지 말했을 때 제가 말을 끊었어요. 그 뒤 내용은 듣지 못했어요.)';
  }

  @override
  String get speechCallCutEarly => '(말을 시작하자마자 제가 끊어버렸어요. 이 답변은 듣지 못했어요.)';

  @override
  String get speechCallCue => '생각 중 알림음';

  @override
  String get speechCallCueHint => '답변이 바로 나오지 않을 때 아직 생각 중임을 알리는 작은 소리가 나요';

  @override
  String get speechCallBackground => '백그라운드 통화 유지';

  @override
  String get speechCallBackgroundHint => '다른 앱으로 전환하거나 화면을 잠가도 통화를 유지해요. 끄거나 시스템이 백그라운드 권한을 회수하면 통화가 종료돼요';

  @override
  String get speechLiveSection => '실시간 자막';

  @override
  String get speechLiveName => '스트리밍 인식 모델';

  @override
  String get speechLiveSystemName => '시스템 인식 (중국어 표준어)';

  @override
  String get speechLiveSystemReadyNote => 'HarmonyOS에서 제공하므로 모델을 다운로드할 필요가 없으며 통화 시 자동으로 사용해요';

  @override
  String get speechLiveSystemBusy => '사용 중';

  @override
  String get speechLiveSystemBusyNote => '음성 입력이나 다른 인식 기능이 사용 중이에요. 끝난 뒤 다시 시도를 눌러주세요';

  @override
  String speechLiveSystemFailedNote(String reason) {
    return '이 기기에서 지금 시스템 인식을 사용할 수 없어요: $reason';
  }

  @override
  String get speechLiveSystemFooter =>
      '실시간 자막과 끼어들기 감지는 HarmonyOS 기기 내에서 처리돼요.\n\nAI에게 보내는 텍스트는 위에서 선택한 방식을 그대로 사용하며, 클라우드 선택 시 녹음이 업로드돼요.';

  @override
  String speechLiveAbsentNote(String mb) {
    return '다운로드하면 통화 중 실시간 자막과 더 민감한 끼어들기 감지를 지원해요. 약 $mb, 기기에서 로컬 실행';
  }

  @override
  String speechLiveReadyNote(String mb) {
    return '$mb 사용 중, 통화 시 자동으로 사용해요';
  }

  @override
  String get speechLiveBlocked => '중지됨';

  @override
  String get speechLiveBlockedNote => '이 기기에서 실행 오류가 발생해 실시간 자막이 중지되었어요(통화는 정상 작동해요). 삭제 후 다시 다운로드해 시도해 보세요.';

  @override
  String get speechLiveFooter =>
      '실시간 자막과 끼어들기 감지는 모두 기기 내에서 처리돼요.\n\nAI에게 보내는 텍스트는 위에서 선택한 방식을 그대로 사용하며, 클라우드 선택 시 녹음이 업로드돼요.';

  @override
  String get speechLiveDeleteTitle => '스트리밍 인식 모델을 삭제할까요?';

  @override
  String get speechLiveDeleteBody => '삭제하면 통화 중 실시간 자막이 표시되지 않아요. 언제든 다시 다운로드할 수 있어요.';

  @override
  String get speechCallStarting => '연결 중';

  @override
  String get speechCallListening => '듣고 있어요';

  @override
  String get speechCallHearing => '말하는 중';

  @override
  String get speechCallThinking => '생각 중';

  @override
  String get speechCallSpeaking => '말하는 중, 라이트를 탭하면 건너뛸 수 있어요';

  @override
  String get speechCallMuted => '음소거됨';

  @override
  String get speechCallEnded => '통화가 종료되었어요';

  @override
  String get speechCallEndPermission => '마이크 권한이 없어요';

  @override
  String get speechCallEndMicrophone => '마이크가 다른 앱에서 사용 중이거나 열 수 없어요';

  @override
  String get speechCallEndNoRecognizerSignedIn =>
      '통화 녹음을 인식할 수 없어요. 현재 연결에서는 로그인한 계정으로 DeepSeek 음성을 결제할 수 없어요(DSH 버전이 오래되었거나 DSH Remote 경유 중).\n\nDeepSeek API 키를 입력하거나 \'설정 › 음성\'에서 음성 모델을 다운로드해 주세요.';

  @override
  String get speechCallEndNoRecognizer => '통화에는 음성 인식이 필요해요. DeepSeek 계정에 로그인하거나 API 키를 입력하거나 음성 모델을 다운로드해 주세요.';

  @override
  String get speechCallEndBackground => '백그라운드로 전환되면 통화가 종료돼요';

  @override
  String get speechCallEndFailed => '녹음 오류가 발생해 통화가 종료되었어요';

  @override
  String get speechCallSendFailed => '전송하지 못했어요. 다시 말씀해 주세요';

  @override
  String get speechCallSkipHint => '이 답변 건너뛰기';

  @override
  String get speechCallTranscript => '자막';

  @override
  String get speechCallTranscriptHint => '이번 통화의 전체 자막';

  @override
  String get speechCallTranscriptEmpty => '아직 대화가 없어요. 서로 나눈 말이 한 문장씩 여기에 기록돼요.';

  @override
  String get speechCallTranscriptCut => '여기서 말을 끊었어요';

  @override
  String get speechCallMute => '음소거';

  @override
  String get speechCallUnmute => '음소거 해제';

  @override
  String get speechCallHangUp => '통화 종료';

  @override
  String get speechCallSpeakerOn => '스피커';

  @override
  String get speechCallEarpiece => '수화기';

  @override
  String get speechBackdropTitle => '통화 배경';

  @override
  String get speechCallSettings => '통화 설정';

  @override
  String get speechCallPause => '말끝 대기 시간';

  @override
  String get speechCallPauseQuick => '빠르게';

  @override
  String get speechCallPauseNormal => '보통';

  @override
  String get speechCallPausePatient => '느긋하게';

  @override
  String get speechCallPauseHint => '말하다가 자주 멈춰서 말이 끊긴다면 \'느긋하게\'를, 반응이 느리게 느껴지면 \'빠르게\'를 선택하세요.';

  @override
  String get speechCallSpeechSection => '목소리 및 인식';

  @override
  String get speechCallVoice => '컴패니언 목소리';

  @override
  String get speechCallSpeechHint => '변경 사항은 다음 문장부터 적용돼요.';

  @override
  String get speechBackdropSea => '심해';

  @override
  String get speechBackdropImage => '내 이미지';

  @override
  String get speechBackdropImagePick => '이미지 선택';

  @override
  String get speechBackdropCompanion => '컴패니언';

  @override
  String get speechBackdropHint => '자막이 잘 보이도록 이미지가 부드럽게 흐려지고 어두워져요. 컴패니언을 선택하면 목소리에 맞춰 함께 말해요.';

  @override
  String get speechBackdropHintChange => '\'내 이미지\'를 한 번 더 누르면 다른 이미지로 바꿀 수 있어요. 컴패니언을 선택하면 목소리에 맞춰 함께 말해요.';

  @override
  String get speechBackdropNoCompanion => '먼저 컴패니언 하우스에 초대해야 통화 화면에 불러올 수 있어요.';

  @override
  String get speechBackdropReplace => '이미지 변경';

  @override
  String get speechBackdropPickFailed => '이 이미지는 사용할 수 없어요. 다른 이미지를 선택해 주세요';

  @override
  String get speechCallVisual => '라이트 효과';

  @override
  String get speechCallVisualRing => '링';

  @override
  String get speechCallVisualMono => '라인';

  @override
  String get speechCallVisualGlass => '오브';

  @override
  String get speechInsecure => '서비스 URL이 HTTPS가 아니라 유출 방지를 위해 키를 전송하지 않아요.';

  @override
  String starPromptTitle(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: '작은 고래가 DSH Go에서 함께한 지 벌써 $hours시간이 되었어요⁠~',
      one: '작은 고래가 DSH Go에서 함께한 지 벌써 1시간이 되었어요⁠~',
      zero: '작은 고래가 DSH Go에서 함께한 지 벌써 30분이 되었어요⁠~',
    );
    return '$_temp0';
  }

  @override
  String get starPromptBody => 'DSH Go는 무료 오픈소스 프로젝트예요. 모바일 경험이 조금이라도 편해졌다면 GitHub Star로 응원해 주세요. 작은 고래에게 정말 큰 힘이 돼요!';

  @override
  String get starPromptPlea => '부탁드려요~ 정말 큰 힘이 된답니다!!';

  @override
  String get starPromptBody2 =>
      '여기가 꽤 마음에 드셨나 봐요! Star를 누르는 데는 몇 초밖에 안 걸리지만, 더 많은 분이 DSH Go를 발견하는 데 도움이 되고 작은 고래도 힘이 나요!';

  @override
  String get starPromptPlea2 => '딱 한 분, 바로 당신의 별 하나가 기다리고 있어요~';

  @override
  String get starPromptBody3 =>
      'DSH Go는 광고도 없고 무료예요. 여러분의 Star 덕분에 더 많은 사람에게 닿을 수 있어요. 도움이 되었다면 작은 고래에게 별 하나 선물해 주실래요?';

  @override
  String get starPromptPlea3 => '작은 고래가 반짝이는 눈으로 기다리고 있어요~';

  @override
  String get starPromptBody4 => '그동안 작은 고래는 늘 여기 있었어요. DSH Go가 매일 여는 앱이 되었다면, Star는 개발자에게 줄 수 있는 최고의 보답이에요.';

  @override
  String get starPromptPlea4 => '딱 한 번만 눌러 주세요~';

  @override
  String get starPromptBody5 => '이번이 마지막 부탁이에요. 눌러 주시든 아니든 작은 고래는 앞으로도 계속 곁에 있을게요. 혹시 마음이 내킨다면 Star로 작은 고래를 웃게 해 주세요!';

  @override
  String get starPromptPlea5 => '마지막으로 부탁드릴게요!';

  @override
  String get starPromptStar => 'GitHub에서 Star 누르기';

  @override
  String get starPromptDone => '이미 눌렀어요';

  @override
  String get starPromptLater => '다음에 할게요';

  @override
  String get starSettingsTitle => 'DSH Go에 Star 보내기';

  @override
  String get starMonthTitle => 'DSH Go가 한 달이 되었어요⁠~';

  @override
  String get starMonthBody =>
      '공개 베타 한 달 동안 20번 넘게 업데이트하며 수많은 기능을 더했고, 여전히 무료 오픈소스예요. Star가 많을수록 더 많은 사람이 알게 돼요. 한 달 생일을 맞아 별 하나 보내 주실래요?';

  @override
  String get starMonthPlea => '벌써 3.5만 명 넘는 분들이 별을 밝혀 주셨어요. 이제 당신의 별 하나만 남았어요⁠~ 모두를 위한 AI를 함께 만들어요!';

  @override
  String get hubStartPage => '시작 페이지';

  @override
  String get hubChatSuggestions => '채팅 추천';

  @override
  String get hubChatSuggestionsHint => '시작 페이지에 채팅 추천 표시';

  @override
  String get searchKwChatSuggestions => '시작 페이지,빈 화면,새 채팅,채팅 추천,추천 카드,start page,chat suggestions';

  @override
  String get phoneStartupFailureStopping => '시작 실패, 중지 중';

  @override
  String phoneStartupFailureStoppingDetail(String reason) {
    return '시작하지 못해 중지하고 있어요. $reason';
  }

  @override
  String get phoneStartupTokenTimeout => '시작 시간이 초과되었어요(180초 동안 시작 토큰을 받지 못함). 로그를 확인해 주세요.';

  @override
  String get phoneStartupPortNotReady => '시작 토큰은 받았지만 로컬 서비스 포트가 준비되지 않았어요. 로그를 확인해 주세요.';

  @override
  String get stateDiagnosticsSubject => 'DSH Go 진단 패키지';

  @override
  String get stateStoragePermission => '저장소 권한이 없어 \'다운로드\'에 저장할 수 없어요';

  @override
  String get stateDiagnosticsStorageFull => '저장 공간이 부족해 진단 패키지를 만들지 못했어요';

  @override
  String get stateDiagnosticsExportFailed => '진단 패키지를 내보내지 못했어요';

  @override
  String get stateForumUnreachable => '포럼에 연결하지 못했어요';

  @override
  String get stateSignInExpired => '로그인이 만료되었어요. 다시 로그인해 주세요';

  @override
  String get stateForbidden => '권한이 없어요';

  @override
  String get stateForumContentMissing => '내용이 없거나 삭제되었어요';

  @override
  String get stateTooManyActions => '요청이 너무 잦아요. 잠시 후 다시 시도해 주세요';

  @override
  String get stateForumSendFailed => '전송하지 못했어요';

  @override
  String get stateForumServerError => '포럼에 일시적인 문제가 발생했어요';

  @override
  String get stateBrowserOpenFailed => '브라우저를 열지 못했어요';

  @override
  String get stateSignInStartFailed => '로그인을 시작하지 못했어요';

  @override
  String get stateSignInIncompleteRetry => '로그인이 완료되지 않았어요. 다시 시도해 주세요';

  @override
  String get statePluginLabel => '플러그인';

  @override
  String get stateConfigLabel => '구성';

  @override
  String get stateConfigShare => '구성 공유';

  @override
  String get stateShareCode => '공유 코드';

  @override
  String get stateCopyShareCodeFirst => '먼저 공유 화면에서 공유 코드를 복사해 주세요';

  @override
  String get stateFileOpenFailed => '이 파일을 열 수 없어요';

  @override
  String get stateLinkOpenFailed => '이 링크를 열 수 없어요';

  @override
  String get stateAlertPublicDone => '턴이 완료되었어요';

  @override
  String get stateAlertPublicFailed => '턴에서 오류가 발생했어요';

  @override
  String get stateAlertPublicStopped => '턴이 중지되었어요';

  @override
  String get stateAlertPublicApproval => '승인이 필요한 단계가 있어요';

  @override
  String get stateAlertPublicQuestion => '답변이 필요한 질문이 있어요';

  @override
  String get stateAlertTurnDone => '이번 턴이 완료되었어요';

  @override
  String get stateAlertOutputLimit => '종료됨 · 단일 출력 길이 한도에 도달했어요';

  @override
  String get stateAlertTurnBlocked => '이번 턴이 차단되었어요';

  @override
  String get stateAlertEngineRestarted => '중단됨 · 이번 턴이 완료되지 않았어요';

  @override
  String get stateAlertMissingKey => '오류 · API 키가 설정되지 않았어요';

  @override
  String get stateAlertTurnFailed => '이번 턴에서 오류가 발생했어요';

  @override
  String get stateRunCommand => '명령 실행';

  @override
  String get stateWriteFile => '파일 쓰기';

  @override
  String get stateEditFile => '파일 수정';

  @override
  String get stateOpenPage => '웹페이지 열기';

  @override
  String get stateWebSearch => '웹 검색';

  @override
  String get stateAlertQuestion => '질문이 있어요';

  @override
  String get stateSizeSmall => '작게';

  @override
  String get stateSizeStandard => '표준';

  @override
  String get stateSizeLarge => '크게';

  @override
  String get stateSizeCustom => '사용자 지정';

  @override
  String get statePetDone => '다 끝났어요';

  @override
  String get statePetFailed => '문제가 생겼어요';

  @override
  String get statePhoneNotReady => '휴대폰 제어 모듈이 준비되지 않았어요';

  @override
  String get stateBackgroundRestricted => '시스템이 백그라운드 네트워크를 제한하고 있어요';

  @override
  String get stateBackgroundFinish => '백그라운드에서도 채팅이 끝까지 실행되도록 해요';

  @override
  String get stateDeepSeekAccount => 'DeepSeek 계정';

  @override
  String get stateAccountUnreachable => 'DeepSeek에 연결할 수 없어요';

  @override
  String get stateAccountUnavailable => '지금은 DeepSeek에 로그인할 수 없어요';

  @override
  String get stateSignInIncomplete => '로그인이 완료되지 않았어요';

  @override
  String get stateSignInTimeout => '로그인 시간이 초과되었어요';

  @override
  String get stateSignInSaveFailed => '로그인 정보를 저장하지 못했어요';

  @override
  String get stateEngineNotReady => '엔진이 아직 준비되지 않았어요';

  @override
  String get stateSignInInterrupted => '로그인이 중단되었어요';

  @override
  String get stateAccountUnsupported => '현재 엔진에서는 계정 로그인을 지원하지 않아요';

  @override
  String get stateCheckPhoneNetwork => '휴대폰 네트워크를 확인한 뒤 다시 시도해 주세요';

  @override
  String get stateServiceUnavailableRetry => '서비스를 일시적으로 사용할 수 없어요. 잠시 후 다시 시도해 주세요';

  @override
  String get stateAuthorizationFailed => '인증에 실패했어요. 다시 로그인해 주세요';

  @override
  String get stateAuthorizationExpired => '인증 페이지가 만료되었어요. 다시 로그인해 주세요';

  @override
  String get stateRestartEngineRetry => '\'엔진\' 페이지에서 재시작한 뒤 다시 시도해 주세요';

  @override
  String get stateEngineStartingRetry => '엔진이 시작 중이에요. 잠시 후 다시 시도해 주세요';

  @override
  String get stateEngineDisconnectedSignIn => '엔진 연결이 끊겼어요. 다시 로그인해 주세요';

  @override
  String get stateUpdateRuntimeOrKey => '런타임을 업데이트하거나 API 키를 사용해 주세요';

  @override
  String get stateEngineDisconnected => '엔진 연결 끊김';

  @override
  String get stateAgentError => '오류';

  @override
  String get stateNotRunning => '실행 중이 아님';

  @override
  String get stateAgentOneShot => '일회성';

  @override
  String get stateAgentContinuable => '이어서 실행 가능';

  @override
  String get stateAgentExternal => '외부 작업';

  @override
  String get stateSubagent => '서브 에이전트';

  @override
  String get stateParentChat => '상위 채팅';

  @override
  String get statePreparing => '준비 중';

  @override
  String get stateIconMist => '미스트 블루';

  @override
  String get stateIconNight => '나이트폴';

  @override
  String get stateIconFrost => '프로스트 화이트';

  @override
  String get stateIconInk => '잉크';

  @override
  String get stateAppDisclaimer => 'DeepSeek Harness 기반 · 비공식 DeepSeek 앱';

  @override
  String get stateWallpaper => '배경화면';

  @override
  String get stateFileMissing => '파일을 찾을 수 없어요. 삭제되었거나 이동되었을 수 있어요';

  @override
  String get stateFileNoApp => '이 기기에 해당 파일 형식을 열 수 있는 앱이 없어요';

  @override
  String get stateFileConnectionLimit => '파일이 너무 커서 이 연결로 전송할 수 없어요';

  @override
  String get stateFileReadUnsupported => '이 연결에서는 파일을 읽을 수 없어요';

  @override
  String get stateArtifactImage => '이미지';

  @override
  String get stateArtifactDocument => '문서';

  @override
  String get stateArtifactSheet => '스프레드시트';

  @override
  String get stateArtifactSlides => '프레젠테이션';

  @override
  String get stateArtifactArchive => '압축 파일';

  @override
  String get stateArtifactAudio => '오디오';

  @override
  String get stateArtifactVideo => '동영상';

  @override
  String get stateArtifactWeb => '웹페이지';

  @override
  String get stateArtifactText => '텍스트';

  @override
  String get stateArtifactFile => '파일';

  @override
  String get statePrivateKeyTooLarge => '파일이 너무 커서 개인 키가 아닌 것 같아요';

  @override
  String get stateBotTeamBusy => '다른 DSH 인스턴스가 이 팀을 사용 중이에요';

  @override
  String get stateBotOperationFailed => '작업을 완료하지 못했어요. 다시 시도해 주세요';

  @override
  String get stateBotMissing => '이 호스트에는 DS Bot이 없어요';

  @override
  String get stateHostAuthFailed => '호스트 인증에 실패했어요';

  @override
  String get stateUnexpectedError => '문제가 발생했어요';

  @override
  String get stateGroupChat => '그룹 채팅';

  @override
  String get stateBotNewMessage => '봇 새 메시지';

  @override
  String get stateChatAgentBusy => 'AI가 바빠요. 잠시 후 다시 시도해 주세요';

  @override
  String get stateChatWriterHeld => '이 채팅이 다른 곳에서 사용 중이에요';

  @override
  String get stateChatModelUnavailable => '이 모델은 지금 사용할 수 없어요';

  @override
  String get stateChatAttachmentInvalid => '이 첨부 파일은 보낼 수 없어요';

  @override
  String get stateChatForkUnavailable => '여기서는 분기할 수 없어요';

  @override
  String get stateChatPresetBroken => '현재 프리셋의 플러그인 중 로드에 실패한 항목이 있어요';

  @override
  String get stateChatPresetMissing => '현재 프리셋을 찾을 수 없어요';

  @override
  String stateChatPresetGone(String preset) {
    return '\'$preset\' 프리셋을 찾을 수 없어요. 이를 제공하는 플러그인이 제거되었거나 현재 엔진 버전과 호환되지 않을 수 있어요';
  }

  @override
  String get stateChatImagesTooLarge => '이미지가 너무 커요. 개수를 줄여서 다시 보내 주세요';

  @override
  String get stateChatSyncInterrupted => '채팅 동기화가 중단되었어요';

  @override
  String get stateChatSynchronizing => '채팅 동기화 중';

  @override
  String get stateChatSyncRetry => '다시 동기화';

  @override
  String get stateChatSyncRequired => '채팅이 아직 동기화되지 않았어요. 다시 동기화한 뒤 시도해 주세요';

  @override
  String get stateChatAutoApproveFailed => '자동 허용에 실패했어요';

  @override
  String get stateCommandMissing => '존재하지 않는 명령이에요';

  @override
  String get stateCommandFailed => '명령이 실행되지 않았어요';

  @override
  String get stateChatStopSteered => '이번 턴을 멈추지 못해 중간 개입 메시지로 전송했어요';

  @override
  String get stateChatTextOnlyModel => '모델이 이미지 인식을 선언하지 않아 파일로 전송했어요. 다른 모델로 바꾸거나 입력을 \'텍스트 및 이미지\'로 설정해 주세요';

  @override
  String get stateAttachmentUploadFailed => '첨부 파일 업로드에 실패했어요';

  @override
  String get stateChatImageModelRequired => '모델이 이미지 인식을 선언하지 않았어요. 다른 모델로 바꾸거나 입력을 \'텍스트 및 이미지\'로 설정한 뒤 보내 주세요';

  @override
  String get stateSendFailed => '전송하지 못했어요';

  @override
  String get stateChatStopFailed => '중지하지 못했어요. 다시 시도해 주세요';

  @override
  String get stateChatTurnEnded => '이번 턴이 이미 끝났어요. 메시지는 새 턴으로 전송돼요';

  @override
  String get stateChatSteerFailed => '중간 개입 전송에 실패했어요';

  @override
  String get stateChatUndoTooLate => '너무 늦었어요. AI가 이미 이 메시지를 읽었어요';

  @override
  String get stateChatUndoFailed => '되돌리기에 실패했어요';

  @override
  String get stateChatApprovalFailed => '승인 제출에 실패했어요';

  @override
  String get stateChatAnswerFailed => '답변 제출에 실패했어요';

  @override
  String get stateChatModelSwitchFailed => '모델 전환에 실패했어요';

  @override
  String get stateChatHistoryFailed => '기록을 불러오지 못했어요';

  @override
  String get stateChatBranchLastReply => '완료된 턴의 마지막 응답에서만 분기할 수 있어요';

  @override
  String get stateChatBranchFailed => '분기하지 못했어요';

  @override
  String get stateChatEarlierHistoryFailed => '이전 기록을 불러오지 못했어요';

  @override
  String get stateChatNoEarlierHistory => '이 메시지 이전의 기록이 없어 작업을 계속할 수 없어요';

  @override
  String get stateCommandNewDescription => '새 채팅 시작';

  @override
  String get stateModelLabel => '모델';

  @override
  String get stateCommandModelDescription => '모델 및 추론 깊이 변경';

  @override
  String get stateCommandExportLabel => '로그 내보내기';

  @override
  String get stateCommandExportDescription => '이 채팅의 전체 기록을 ZIP으로 묶어 공유하거나 \'다운로드\'에 저장해요';

  @override
  String get stateAllFeatures => '전체 기능';

  @override
  String get stateCommandFeaturesDescription => 'DSH Web의 모든 기능 바로가기';

  @override
  String get stateCompactLabel => '압축';

  @override
  String get stateCommandCompactDescription => '이전 대화를 압축해 컨텍스트 여유 공간을 확보해요';

  @override
  String get statePermissionLabel => '권한';

  @override
  String get stateCommandPermissionDescription => '권한 프리셋 전환 (샌드박스 모드 및 승인 정책)';

  @override
  String get stateCommandPermissionHint => '<프리셋 이름>';

  @override
  String get statePlanLabel => '계획';

  @override
  String get stateCommandPlanDescription => '계획 모드 들어가기 또는 나가기';

  @override
  String get stateGoalLabel => '목표';

  @override
  String get stateCommandGoalDescription => '장기 작업 목표 설정 또는 보기';

  @override
  String get stateFeedbackLabel => '피드백';

  @override
  String get stateCommandFeedbackDescription => '현재 채팅에 대한 피드백 보내기';

  @override
  String get stateCommandFeedbackHint => '<내용>';

  @override
  String get stateShareFileTooLarge => '파일이 너무 커서 추가하지 못했어요';

  @override
  String get stateShareFileUnreadable => '파일을 읽지 못했어요';

  @override
  String get stateShareImagesOnly => '이 호스트에는 이미지만 보낼 수 있어요';

  @override
  String get stateComposerInserted => '입력창에 넣었어요';

  @override
  String get stateCordisPending => '승인 대기';

  @override
  String get stateCordisStarting => '시작 중';

  @override
  String get stateCordisRunFailed => '실행 실패';

  @override
  String get stateCordisNoApproval => '실행 권한을 얻지 못했어요';

  @override
  String get stateCordisBackendFailed => '백그라운드 구성 요소를 시작하지 못했어요';

  @override
  String get stateCordisClientLoadFailed => '인터페이스를 불러오지 못했어요';

  @override
  String get stateCordisRenderFailed => '인터페이스 표시에 오류가 발생했어요';

  @override
  String get stateCordisFailed => '실행하지 못했어요';

  @override
  String get stateDrawerAll => '전체';

  @override
  String get stateDrawerUnread => '읽지 않음';

  @override
  String get stateDrawerToday => '오늘';

  @override
  String get stateDrawerThisWeek => '이번 주';

  @override
  String get stateDrawerEarlier => '이전';

  @override
  String get stateEngineAuthFailed => '엔진 인증에 실패했어요';

  @override
  String get stateChatMissing => '이 채팅은 더 이상 존재하지 않아요';

  @override
  String get stateChatFormatUnsupported => '현재 엔진이 이 채팅 로그 형식을 읽을 수 없어요. 진단 패키지를 내보내 확인해 주세요';

  @override
  String get stateEngineUnsupported => '현재 엔진 버전에서는 지원하지 않아요';

  @override
  String get stateEngineServiceUnavailable => '엔진 서비스가 준비되지 않았어요. 로그를 확인하거나 진단 패키지를 내보내 주세요';

  @override
  String get stateEngineOperationUnavailable => '엔진이 지금 이 작업을 실행할 수 없어요. 엔진 로그를 확인해 주세요';

  @override
  String get stateSettingsRefreshed => '다른 곳에서 변경되어 새로고침했어요';

  @override
  String get stateCredentialFromEnvironment => '엔진 실행 환경에서 제공된 키라 여기서 수정할 수 없어요';

  @override
  String get stateSettingsFromFile => '구성 파일에 의해 고정됨';

  @override
  String get stateSettingsInteger => '정수를 입력해 주세요';

  @override
  String get stateSettingsInvalidFormat => '형식이 올바르지 않아요';

  @override
  String get stateSettingsReadOnly => '엔진 설정이 읽기 전용이에요';

  @override
  String get statePluginDisabled => '플러그인이 비활성화되어 있어요';

  @override
  String get stateSettingsRestartRequired => '이 항목은 엔진을 재시작해야 변경할 수 있어요';

  @override
  String get stateSettingsInvalidValue => '올바르지 않은 값이에요';

  @override
  String get stateSettingsRejected => '엔진이 이 값을 거부했어요';

  @override
  String get stateInventoryEnabled => '활성화됨';

  @override
  String get stateInventoryDisabled => '비활성화됨';

  @override
  String get stateLoading => '불러오는 중';

  @override
  String get stateInventoryWaiting => '종속성 대기 중';

  @override
  String get stateInventoryConditional => '조건부 활성';

  @override
  String get stateBundleBuiltIn => 'DSH 내장';

  @override
  String get stateBundleHeadless => '헤드리스';

  @override
  String get stateConfigFile => '구성 파일';

  @override
  String get stateGoalEmpty => '목표는 비어 있을 수 없어요';

  @override
  String get stateGoalPauseFailed => '일시 중지하지 못했어요';

  @override
  String get stateGoalResumeFailed => '재개하지 못했어요';

  @override
  String get stateGoalClearOffline => '지우지 못했어요: 엔진에 연결할 수 없어요';

  @override
  String get stateGoalClearFailed => '지우지 못했어요';

  @override
  String get stateGoalStale => '목표가 방금 변경되었어요. 다시 시도해 주세요';

  @override
  String get stateGoalMissing => '목표가 더 이상 존재하지 않아요';

  @override
  String get stateGoalChatNotReady => '채팅이 준비되지 않았어요. 잠시 후 다시 시도해 주세요';

  @override
  String get stateGoalTurnsExhausted => '남은 턴이 없어요';

  @override
  String get stateGoalStateChanged => '목표 상태가 변경되었어요';

  @override
  String get stateSshHost => 'SSH 호스트';

  @override
  String get stateHostBrowserFailed => '브라우저를 열지 못했어요. 로그인 링크를 복사해 직접 열어 주세요.';

  @override
  String get stateSignInFailed => '로그인하지 못했어요';

  @override
  String get stateMarketTooLarge => '플러그인 카탈로그가 너무 커서 다운로드를 중지했어요';

  @override
  String get stateMarketUnreachable => '플러그인 카탈로그에 연결할 수 없어요';

  @override
  String get stateMarketInsecure => '플러그인 카탈로그와 보안 연결을 맺지 못했어요';

  @override
  String get stateMarketTimeout => '플러그인 카탈로그 로드 시간이 초과되었어요';

  @override
  String get stateMarketInterrupted => '플러그인 카탈로그 다운로드가 중단되었어요';

  @override
  String get stateRegistryDefault => '기본 레지스트리';

  @override
  String get stateRegistryNpm => 'npm 공식 레지스트리';

  @override
  String get stateRegistryMirror => 'npmmirror 미러';

  @override
  String get statePluginIncompatible => '이 플러그인은 현재 DSH 버전을 지원하지 않아요.';

  @override
  String get statePluginInstallCancelled => '설치를 취소했어요';

  @override
  String get statePluginNoChanges => '변경된 내용이 없어요';

  @override
  String get statePluginIncompatibleTitle => '현재 DSH와 호환되지 않음';

  @override
  String get statePluginNetworkFailed => '네트워크에 연결할 수 없어요';

  @override
  String get statePluginSourceUnreachable => '플러그인 소스 웹사이트에 연결할 수 없어요';

  @override
  String get statePluginDownloadTimeout => '다운로드 시간이 초과되었어요';

  @override
  String get statePluginRegistryUnavailable => '레지스트리가 응답하지 않아요';

  @override
  String get statePluginPnpmMissing => 'pnpm이 없어요';

  @override
  String get statePluginPhonePnpmMissing => '이 기기에 pnpm이 설치되어 있지 않아요';

  @override
  String get statePluginHostPnpmMissing => '이 호스트에 pnpm이 설치되어 있지 않아요';

  @override
  String get statePluginNotFound => '이 플러그인을 찾을 수 없어요';

  @override
  String get statePluginPackageMissing => '레지스트리에 이 패키지가 없어요';

  @override
  String get statePluginTooNew => '버전이 너무 최신이에요';

  @override
  String get statePluginWaitForRelease => '배포 후 24시간이 지나야 설치할 수 있어요';

  @override
  String get statePluginVersionMissing => '이 버전을 찾을 수 없어요';

  @override
  String get statePluginRegistryVersionMissing => '레지스트리에 아직 이 버전이 없어요';

  @override
  String get stateDeviceStorageFull => '기기 저장 공간이 부족해요';

  @override
  String get statePluginNoWritePermission => '쓰기 권한이 없어요';

  @override
  String get statePluginConfigReadOnly => '엔진 구성 디렉터리에 쓸 수 없어요';

  @override
  String get statePluginIntegrityFailed => '파일 무결성 검증에 실패했어요';

  @override
  String get statePluginDownloadIncomplete => '다운로드된 파일이 완전하지 않아요';

  @override
  String get statePluginBuildScripts => '빌드 스크립트 실행이 필요해요';

  @override
  String get statePluginBuildApproval => '빌드 스크립트 승인 대기 중';

  @override
  String get statePluginAlreadyInstalled => '이미 설치되어 있어요';

  @override
  String get statePluginUninstallFirst => '버전을 바꾸려면 먼저 제거해 주세요';

  @override
  String get statePluginInvalid => 'DSH 플러그인이 아니에요';

  @override
  String get statePluginNoEntry => '이 패키지에 플러그인 진입점이 없어 설치를 되돌렸어요';

  @override
  String get statePluginInUse => '플러그인이 사용 중이에요';

  @override
  String get statePluginHasDependents => '다른 플러그인이 이 플러그인에 의존하고 있어요';

  @override
  String get statePluginManagedElsewhere => '여기서 수정할 수 없어요';

  @override
  String get statePluginEngineManaged => '이 플러그인은 엔진이 별도로 관리해요';

  @override
  String get statePluginAuthorizationExpired => '인증이 만료되었어요';

  @override
  String get statePluginBuildChanged => '빌드 스크립트가 변경되었어요. 플러그인을 다시 설치해 주세요';

  @override
  String get statePluginInvalidAddress => '올바르지 않은 설치 주소예요';

  @override
  String get statePluginCatalogInvalidAddress => '플러그인 카탈로그의 설치 주소가 올바르지 않아요';

  @override
  String get statePluginOperationIncomplete => '작업이 완료되지 않았어요';

  @override
  String get statePluginRemoteForbidden => '이 호스트는 원격 설치를 허용하지 않아요';

  @override
  String get statePluginRelayToggleOnly => '릴레이 연결에서는 플러그인 켜기/끄기만 가능해요';

  @override
  String get statePluginManagementUnsupported => '호스트가 플러그인 관리를 지원하지 않아요';

  @override
  String get statePluginEngineUnsupported => '현재 엔진이 플러그인 관리를 지원하지 않아요';

  @override
  String get statePluginResultMissing => '설치 결과를 받지 못했어요';

  @override
  String get statePluginResultPending => '설치 결과 확인 대기 중';

  @override
  String get statePluginDisconnected => '연결이 끊어졌어요';

  @override
  String get statePluginQueued => '대기 중';

  @override
  String get statePluginRemoving => '이전 버전 제거 중';

  @override
  String get statePluginInstalling => '다운로드 및 설치 중';

  @override
  String get statePluginApplying => '활성화 중';

  @override
  String get statePluginCancelling => '취소 중';

  @override
  String get statePluginInstalledRestart => '설치됨, 재시작 후 적용돼요';

  @override
  String get statePluginInstallFailed => '설치하지 못했어요';

  @override
  String get statePluginConnectFirst => '연결한 뒤 플러그인을 설치할 수 있어요';

  @override
  String get stateProviderOpenAi => 'OpenAI 호환';

  @override
  String get stateProviderAnthropic => 'Anthropic 호환';

  @override
  String get stateProviderUrlRequired => 'Base URL을 입력해 주세요';

  @override
  String get stateProviderUrlInvalid => 'http:// 또는 https://로 시작하는 전체 주소를 입력해 주세요';

  @override
  String get stateProviderUrlSuffix => '? 또는 # 뒤의 부분을 지워 주세요';

  @override
  String get stateProviderKeyRequired => 'API 키를 입력해 주세요';

  @override
  String get stateProviderKeyOnly => '변수명 없이 키 값만 붙여넣어 주세요';

  @override
  String get stateProviderKeyQuotes => '양쪽 따옴표를 지워 주세요';

  @override
  String get stateProviderKeyInvalid => '키에 사용할 수 없는 문자가 포함되어 있어요';

  @override
  String get stateProviderModelRequired => '모델 ID를 입력해 주세요';

  @override
  String get stateProviderModelSpaces => '모델 ID에는 공백을 넣을 수 없어요';

  @override
  String get stateProviderAlreadyAdded => '이미 추가되었어요';

  @override
  String get stateProviderConflict => '제공업체 정보가 방금 변경되었어요. 돌아간 뒤 다시 시도해 주세요';

  @override
  String get stateProviderUnsupported => '현재 엔진 버전에서는 이 작업을 지원하지 않아요';

  @override
  String get stateProviderKeyRejected => 'API 키가 올바르지 않거나 권한이 없어요';

  @override
  String get stateProviderModelsMissing => '모델 목록을 찾지 못했어요. Base URL을 확인하거나, 목록을 제공하지 않는 서비스라면 직접 추가해 주세요';

  @override
  String get stateProviderRateLimited => '요청이 너무 잦아요. 잠시 후 다시 시도해 주세요';

  @override
  String get stateProviderResponseTooLarge => '응답 크기가 너무 커요';

  @override
  String get stateProviderUnreachable => '이 주소에 연결할 수 없어요. Base URL과 네트워크를 확인해 주세요';

  @override
  String get stateProviderModelsUnreadable => '모델 목록을 읽지 못했어요. Base URL을 확인해 주세요';

  @override
  String get stateProviderManualModels => '이 프로토콜은 모델 목록 가져오기를 지원하지 않아요. 직접 추가해 주세요';

  @override
  String get stateProviderConfigRejected => '엔진이 이 구성을 거부했어요. 프로토콜과 모델을 확인해 주세요';

  @override
  String get stateProviderOffline => '엔진에 연결할 수 없어요';

  @override
  String get stateSafeStartupFailed => '시작 실패';

  @override
  String get stateSafeCrashedEarly => '시작 직후 충돌';

  @override
  String get stateSafeCrashedLate => '실행 중 충돌';

  @override
  String get stateSafeKilled => '시스템에 의해 종료됨';

  @override
  String get stateSafeManualEntry => '안전 모드로 직접 진입함';

  @override
  String get stateScheduleNotCreated => '채팅이 끝났지만 자동화 작업이 생성되지 않았어요';

  @override
  String get stateScheduleChatFailed => '채팅에 오류가 발생했어요';

  @override
  String get stateScheduleResultPending => '아직 결과를 기다리고 있어요';

  @override
  String get statePlanPending => '계획 검토 대기';

  @override
  String get stateQuestionPending => '답변 대기';

  @override
  String get stateExportRelayUnsupported => '릴레이 연결에서는 아직 내보내기를 지원하지 않아요';

  @override
  String get stateExportChatMissing => '이 채팅을 찾을 수 없어요';

  @override
  String get stateExportFailed => '내보내지 못했어요';

  @override
  String get stateSizeExtraLarge => '아주 크게';

  @override
  String get stateSubscriptionUnsupported => '현재 엔진에서는 구독 로그인을 지원하지 않아요';

  @override
  String get stateSubscriptionUnreachable => '로그인 서비스에 연결할 수 없어요. 네트워크를 확인한 뒤 다시 시도해 주세요';

  @override
  String get stateSubscriptionSignInFailed => '로그인을 완료하지 못했어요. 다시 시도해 주세요';

  @override
  String get stateSubscriptionTimeout => '요청 시간이 초과되었어요. 네트워크를 확인한 뒤 다시 시도해 주세요';

  @override
  String get stateSubscriptionDisconnected => '엔진 연결이 끊어졌어요. 잠시 후 다시 시도해 주세요';

  @override
  String get stateTerminalLimit => '터미널 개수 한도에 도달했어요';

  @override
  String get stateTerminalStartFailed => '터미널을 시작하지 못했어요';

  @override
  String get stateTerminalDisabledOnHost => '컴퓨터에서 원격 터미널이 꺼져 있어요. 컴퓨터 Remote 설정에서 \'터미널\'을 켠 뒤 다시 시도해 주세요';

  @override
  String get stateTileDuotone => '듀오톤';

  @override
  String get stateTileGeometric => '미니멀 기하학';

  @override
  String get stateTileGlassy => '글래스';

  @override
  String get stateUiNative => '네이티브';

  @override
  String get stateDefaultWorkspace => '기본 워크스페이스';

  @override
  String stateDiagnosticsSaved(String where) {
    return '$where에 저장됨';
  }

  @override
  String get stateDownloadsPrefix => '다운로드/';

  @override
  String stateSharePluginCount(int count) {
    return '플러그인 $count개';
  }

  @override
  String stateShareSkillCount(int count) {
    return '스킬 $count개';
  }

  @override
  String stateShareSettingCount(int count) {
    return '설정 그룹 $count개';
  }

  @override
  String stateAlertCompletedReply(String reply) {
    return '완료됨 · $reply';
  }

  @override
  String stateAlertErrorDetail(String detail) {
    return '오류 · $detail';
  }

  @override
  String stateAlertUseTool(String name) {
    return '도구 사용: $name';
  }

  @override
  String stateAlertApprovalAction(String action) {
    return '승인 대기: $action';
  }

  @override
  String stateAlertApprovalReason(String action, String reason) {
    return '승인 대기: $action · $reason';
  }

  @override
  String stateAlertQuestions(String question, int count) {
    return '질문: $question (총 $count개)';
  }

  @override
  String stateAlertQuestionText(String question) {
    return '질문: $question';
  }

  @override
  String statePetChatsDone(int count) {
    return '채팅 $count개가 완료되었어요';
  }

  @override
  String statePetChatsFailed(int count) {
    return '채팅 $count개에서 오류가 발생했어요';
  }

  @override
  String statePetChatsApproval(int count) {
    return '채팅 $count개가 승인을 기다리고 있어요';
  }

  @override
  String statePetChatsQuestion(int count) {
    return '채팅 $count개가 답변을 기다리고 있어요';
  }

  @override
  String stateAttachmentEmpty(String name) {
    return '\'$name\' 파일이 비어 있어요';
  }

  @override
  String stateAttachmentImageLimit(String name) {
    return '이미지 \'$name\'이(가) 20 MB를 초과해요';
  }

  @override
  String stateAttachmentFileLimit(String name) {
    return '파일 \'$name\'이(가) 200 MB를 초과해요';
  }

  @override
  String get stateAttachmentTotalLimit => '전체 첨부 파일 크기가 400 MB를 초과해요';

  @override
  String stateBotFinished(String name) {
    return '$name의 작업이 끝났어요';
  }

  @override
  String stateBotQuestion(String name, String text) {
    return '$name의 질문: $text';
  }

  @override
  String stateBotApproval(String name, String text) {
    return '$name의 승인 요청: $text';
  }

  @override
  String get stateCommandPlanHint => '[off | 요청]';

  @override
  String get stateCommandGoalHint => '[목표 | clear | pause | resume]';

  @override
  String stateShareReadFailed(String name) {
    return '\'$name\' 파일을 읽지 못했어요';
  }

  @override
  String stateShareAttachmentLimit(int count) {
    return '메시지당 최대 $count개까지 첨부할 수 있어요';
  }

  @override
  String stateShareNamedFileTooLarge(String name) {
    return '\'$name\' 파일이 너무 커서 추가하지 않았어요';
  }

  @override
  String stateShareTextTruncated(int count) {
    return '텍스트가 너무 길어 앞 $count자만 남겼어요';
  }

  @override
  String stateSettingsMinimum(String bound) {
    return '$bound 이상이어야 해요';
  }

  @override
  String stateSettingsMaximum(String bound) {
    return '$bound 이하여야 해요';
  }

  @override
  String stateSettingsMultiple(String bound) {
    return '$bound의 배수여야 해요';
  }

  @override
  String stateSettingsMinLength(int count) {
    return '최소 $count자 이상';
  }

  @override
  String stateSettingsMaxLength(int count) {
    return '최대 $count자 이하';
  }

  @override
  String stateEngineHttpRejected(int status) {
    return '엔진이 요청을 거부했어요 ($status)';
  }

  @override
  String stateGoalActionOffline(String action) {
    return '$action: 엔진에 연결할 수 없어요';
  }

  @override
  String stateHostRemoteLabel(String name) {
    return '$name · 원격';
  }

  @override
  String stateMarketHttpError(int status) {
    return '플러그인 카탈로그를 열 수 없어요 (HTTP $status)';
  }

  @override
  String statePluginRuntimeIncompatible(String version) {
    return '이 플러그인은 현재 DSH 버전($version)을 지원하지 않아요.';
  }

  @override
  String statePluginRequiredVersion(String wanted, String current) {
    return '이 플러그인은 DSH $wanted 버전이 필요해요(현재: $current).';
  }

  @override
  String get statePluginRegistryUnreachable => '레지스트리에 연결할 수 없어요';

  @override
  String statePluginNamedRegistryUnreachable(String registry) {
    return '레지스트리에 연결할 수 없어요 ($registry)';
  }

  @override
  String statePluginBuildsPending(String builds) {
    return '승인 대기 중: $builds';
  }

  @override
  String statePluginRegistryProgress(String registry, int attempt, int attempts) {
    return '\'$registry\'에서 다운로드 중 (레지스트리 $attempt/$attempts)';
  }

  @override
  String stateProviderServiceUnavailable(int status) {
    return '서비스를 일시적으로 사용할 수 없어요 ($status)';
  }

  @override
  String stateProviderServiceStatus(int status) {
    return '서비스가 $status 응답을 반환했어요';
  }

  @override
  String stateProviderKeySaveFailed(String reason) {
    return '제공업체는 저장했지만 키를 저장하지 못했어요: $reason';
  }

  @override
  String stateSafeSuspectPlugins(String what, String plugins) {
    return '$what, 의심 플러그인: $plugins';
  }

  @override
  String stateSafePreflightFailed(String what, String checks) {
    return '$what, 시작 검사 실패: $checks';
  }

  @override
  String get stateListSeparator => ', ';

  @override
  String stateSafeRepairPrompt(String what) {
    return '내 DSH 일반 모드에 문제가 발생했어요($what). \'안전 모드\' 안내에 따라 원인을 파악하고 되돌릴 수 있는 방법으로 web 구성을 고친 뒤, dsh-app-plugins trial로 시험 실행을 검증하고 무엇을 바꿨는지 알려 주세요.';
  }

  @override
  String stateScheduleCreatePrompt(String title, String rule, String args) {
    return '자동화 작업 \'$title\' 생성: $rule.\nschedule_create를 아래 인수 그대로 한 번만 호출하고, 지금 작업 내용을 실행하지는 마세요.\n\n```json\n$args\n```';
  }

  @override
  String stateActionReason(String action, String reason) {
    return '$action: $reason';
  }

  @override
  String stateAlertPreviewRun(String value) {
    return '실행: $value';
  }

  @override
  String stateAlertPreviewWrite(String value) {
    return '쓰기: $value';
  }

  @override
  String stateAlertPreviewEdit(String value) {
    return '수정: $value';
  }

  @override
  String stateAlertPreviewOpen(String value) {
    return '열기: $value';
  }

  @override
  String stateAlertPreviewUse(String value) {
    return '도구 사용: $value';
  }

  @override
  String get stateUiWeb => '웹';

  @override
  String statePluginRegistryProgressUnknown(String registry, int attempt) {
    return '\'$registry\'에서 다운로드 중 (레지스트리 $attempt)';
  }

  @override
  String get stateProviderTokenCountInvalid => '숫자를 입력해 주세요(예: 128K)';

  @override
  String get appSlogan => '언제 어디서나, 가고 싶을 때 바로 Go!';

  @override
  String get statePasteEmpty => '클립보드에 붙여넣을 텍스트가 없어요';

  @override
  String get statePasteDenied => '붙여넣기 권한이 허용되지 않았어요. \'붙여넣기\'를 다시 눌러 주세요';

  @override
  String get statePasteBusy => '붙여넣기 창이 아직 닫히지 않았어요. 완료하거나 취소한 뒤 다시 시도해 주세요';

  @override
  String get statePasteFailed => '클립보드를 읽지 못했어요. 다시 시도하거나 직접 입력해 주세요';

  @override
  String get systemActionsTitle => '시스템 작업';

  @override
  String get systemActionsSubtitle => 'AI가 앱과 시스템 페이지를 대신 열 수 있어요. 언제든 끌 수 있어요';

  @override
  String get systemActionsReady => '켜짐';

  @override
  String get systemActionsWaitingEngine => '켜짐, 로컬 엔진 시작 대기 중';

  @override
  String get systemActionsOffScreen => '켜짐, DSH Go로 돌아오면 사용할 수 있어요';

  @override
  String get systemActionsConnecting => '연결 중';

  @override
  String get systemActionsUnavailable => '켜짐, 일시적으로 연결할 수 없어 재시도 중';

  @override
  String get systemActionsUnsupported => '이 버전에서는 사용할 수 없어요';

  @override
  String get systemActionsToggleFailed => '저장하지 못했어요. 다시 시도해 주세요';

  @override
  String get systemActionsRemoteTitle => '현재 원격 호스트에 연결되어 있어요';

  @override
  String get systemActionsRemoteHint => '시스템 작업은 로컬 엔진 채팅에서만 작동해요';

  @override
  String get systemActionsOnScreenTitle => 'DSH Go가 화면에 있을 때만 작동해요';

  @override
  String get systemActionsOnScreenBody => '시스템이 백그라운드에서 이러한 작업을 실행하지 못하도록 제한해요. AI가 다른 앱을 연 뒤에는 DSH Go로 돌아올 때까지 대기해요.';

  @override
  String get systemActionsCanTitle => '할 수 있는 일';

  @override
  String get systemActionsCanOpen => '앱 또는 링크 열기';

  @override
  String get systemActionsCanOpenHint => '표시 이름이 아닌 패키지 이름으로 앱을 열어요';

  @override
  String get systemActionsCanPages => '캘린더, 전화, 공유, 내비게이션';

  @override
  String get systemActionsCanPagesHint => '시스템 화면만 열어 주며 마지막 단계는 직접 확인해요';

  @override
  String get systemActionsCanSettings => '일부 시스템 설정 페이지';

  @override
  String get systemActionsCanSettingsHint => '모바일 네트워크, 디스플레이, 소리, NFC, 이 앱의 알림 설정';

  @override
  String get systemActionsCanNotify => '알림 보내기';

  @override
  String get systemActionsCanNotifyHint => '알림을 보냈다고 해서 사용자가 확인했는지는 알 수 없어요';

  @override
  String get systemActionsCanClipboard => '클립보드에 쓰기';

  @override
  String get systemActionsCanClipboardHint => '쓰기만 가능하고 읽지는 않아요';

  @override
  String get systemActionsCanHandoff => '사용자에게 넘기기';

  @override
  String get systemActionsCanHandoffHint => '로그인이나 인증 코드는 직접 처리한 뒤 \'계속\'을 누르세요';

  @override
  String get systemActionsCannotTitle => '할 수 없는 일';

  @override
  String get systemActionsCannotScreen => '화면 보기, 다른 앱 안에서 탭하기';

  @override
  String get systemActionsCannotScreenHint => '시스템에서 허용하지 않아요';

  @override
  String get systemActionsCannotOther => '클립보드 읽기, 이름으로 앱 찾기, SMS';

  @override
  String get systemActionsCannotOtherHint => '안정적인 시스템 API가 없어 AI가 지원 불가로 바로 안내해요';

  @override
  String get systemActionsConfirmTitle => '확인 방식';

  @override
  String get systemActionsConfirmValue => '권한 설정 따름';

  @override
  String get systemActionsConfirmHint => '채팅 권한을 따르며 기본값은 매번 묻기, \'전체 권한\'에서는 묻지 않아요';

  @override
  String get systemActionsPermissionNote => '시스템 작업도 이 권한을 공유해요. \'전체 권한\'에서는 묻지 않고 그 외에는 매번 먼저 확인해요.';

  @override
  String get systemActionsLogHint => '실행한 작업과 결과만 기록하며 내용은 저장하지 않아요';

  @override
  String get systemActionsLogEmptyHint => 'AI가 사용한 시스템 작업이 여기에 기록돼요';

  @override
  String get systemActionsOpenedUi => '화면 열림';

  @override
  String get systemActionsResultUnknown => '결과 알 수 없음';

  @override
  String get systemActionsNotSupported => '지원되지 않음';

  @override
  String get systemActionsNotRun => '실행되지 않음';

  @override
  String get systemActionsDisclosureTitle => '시스템 작업을 켜기 전에';

  @override
  String get systemActionsDisclosureIntro => '켜면 AI가 채팅에서 앱과 시스템 페이지를 대신 열 수 있어요. 먼저 아래 내용을 확인해 주세요.';

  @override
  String get systemActionsDisclosureWhatTitle => '할 수 있는 일';

  @override
  String get systemActionsDisclosureWhatBody =>
      '앱/링크 및 캘린더, 전화, 공유, 내비게이션 페이지를 열고, 알림을 보내거나 클립보드에 쓰며, 필요한 단계를 사용자에게 넘겨요.\n\n현재 버전이 시스템 미리 알림을 지원하면 알람과 타이머도 설정할 수 있어요.';

  @override
  String get systemActionsDisclosureWhenTitle => '언제 실행되나요?';

  @override
  String get systemActionsDisclosureWhenBody => '채팅 중 필요하고 DSH Go가 화면에 열려 있을 때만 실행돼요. \'전체 권한\' 채팅을 제외하면 매번 먼저 확인해요.';

  @override
  String get systemActionsDisclosureWhoTitle => '누구에게 전달되나요?';

  @override
  String get systemActionsDisclosureWhoBody => '실행 결과는 채팅으로 돌아오며 현재 선택한 모델로 전송돼요.';

  @override
  String get systemActionsDisclosureNeverTitle => '절대 하지 않는 일';

  @override
  String get systemActionsDisclosureNeverBody =>
      '화면을 보거나 다른 앱을 탭하지 않으며 클립보드를 읽지 않아요. 전화 걸기, 공유, 일정 추가의 마지막 단계는 늘 직접 확인해요.';

  @override
  String get systemActionsDisclosureStopTitle => '어떻게 멈추나요?';

  @override
  String get systemActionsDisclosureStopBody => '여기서 언제든 끌 수 있으며, 작업 인계 안내에서 \'중지\'를 눌러 멈출 수도 있어요.';

  @override
  String get systemActionsHandoffTitle => '직접 진행할 차례예요';

  @override
  String get systemActionsHandoffNote =>
      '작업을 마친 뒤 DSH Go로 돌아와 \'계속\'을 누르세요. \'계속\'은 확인을 뜻할 뿐 AI가 다른 앱 안의 동작을 볼 수는 없어요.';

  @override
  String get systemActionsHandoffFailed => '반영되지 않았어요. 안내가 아직 보이면 다시 눌러 주세요';

  @override
  String get systemActionsResultOpened => '화면을 열었지만 이후 작업이 완료되었는지는 확인할 수 없어요.';

  @override
  String get systemActionsResultContinued => '\'계속\'을 누르셨어요. 확인만 기록되며 다른 앱의 단계가 완료되었음을 보장하지는 않아요.';

  @override
  String get systemActionsResultNotified => '알림을 보냈지만 확인 여부는 알 수 없어요.';

  @override
  String get systemActionsResultReminder => '시스템 미리 알림에 넘겼어요. 지정 시각에 시스템이 실행하며 엔진을 깨우지는 않아요.';

  @override
  String get systemActionsResultClipboard => '텍스트를 클립보드에 썼어요.';

  @override
  String get systemActionsResultUnknownDetail => '호출이 실행되었을 수 있지만 결과를 알 수 없어요. 자동 재시도는 하지 않으니 실제 상태를 직접 확인해 주세요.';

  @override
  String get systemActionsResultUnsupported => 'HarmonyOS에서는 이 작업을 지원하지 않아 실행하지 않았어요.';

  @override
  String get systemActionsResultOffScreen => 'DSH Go가 화면에 표시되지 않아 실행하지 않았어요.';

  @override
  String get systemActionsResultUnavailable => '시스템 작업이 꺼져 있거나 연결할 수 없어 실행하지 않았어요. \'설정 → 시스템 작업\'을 확인해 주세요.';

  @override
  String get systemActionsResultStopped => '중지되었어요.';

  @override
  String get systemActionsResultTimeout => '대기 시간이 초과되어 결과가 없어요.';

  @override
  String get systemActionsResultNotRun => '실행되지 않았어요.';

  @override
  String get catalogSystemActions => '시스템 작업';

  @override
  String get catalogSystemActionsSummary => '앱 및 시스템 페이지 열기';

  @override
  String get searchKwSystemActions => '휴대폰 제어,폰 제어,앱 열기,링크 열기,캘린더,전화,공유,내비게이션,알림,클립보드,인계,알람,타이머,system actions';

  @override
  String get tavernTitle => '태번';

  @override
  String get tavernImport => '가져오기';

  @override
  String get tavernEmptyTitle => '아직 캐릭터가 없어요';

  @override
  String get tavernEmptyMessage => '캐릭터 카드를 골라 시작하거나, DeepSeek의 이전 대화를 이어서 가져와 보세요';

  @override
  String get tavernContinue => '계속하기';

  @override
  String get tavernCharacters => '캐릭터';

  @override
  String tavernImported(String name) {
    return '\'$name\'을(를) 가져왔어요';
  }

  @override
  String get tavernImportLorebook => '캐릭터 카드가 아니라 로어북이에요';

  @override
  String get tavernImportFailed => '이 카드를 읽을 수 없어요';

  @override
  String get tavernCharacterGone => '이 캐릭터는 이미 삭제되었어요';

  @override
  String get tavernDeleteCharacter => '캐릭터 삭제';

  @override
  String tavernDeleteCharacterTitle(String name) {
    return '\'$name\'을(를) 삭제할까요?';
  }

  @override
  String get tavernDeleteCharacterMessage => '이 캐릭터와의 대화도 함께 삭제돼요.';

  @override
  String get tavernGreeting => '첫 인사';

  @override
  String tavernGreetingOf(int index, int count) {
    return '첫 인사 $index/$count';
  }

  @override
  String get tavernStart => '시작';

  @override
  String get tavernContinueLast => '이전 대화 이어하기';

  @override
  String get tavernStartNew => '이 첫 인사로 새 대화 시작';

  @override
  String get tavernChats => '대화';

  @override
  String tavernMessageCount(int count) {
    return '메시지 $count개';
  }

  @override
  String get tavernCreatorNotes => '제작자 노트';

  @override
  String get tavernDefinition => '설정';

  @override
  String tavernComposerHint(String name) {
    return '$name에게 말 걸기…';
  }

  @override
  String get tavernReplying => '답변 생성 중…';

  @override
  String get tavernReady => '준비됨';

  @override
  String get tavernPreviewStatus => '미리보기 · 예시 답변';

  @override
  String get tavernRegenerate => '다시 생성';

  @override
  String get tavernContinueReply => '이어 쓰기';

  @override
  String get tavernDeleteFrom => '이 메시지부터 이후 모두 삭제';

  @override
  String get tavernPrevious => '이전 답변';

  @override
  String get tavernNext => '다음 답변';

  @override
  String get tavernErrorNoKey => '먼저 태번 설정에서 모델을 구성해 주세요. DeepSeek API 키를 입력하거나 채널을 추가할 수 있어요';

  @override
  String get tavernKeyMissing => '아직 모델이 설정되지 않았어요. DeepSeek 키를 입력하거나 채널을 추가해 주세요';

  @override
  String get tavernKeyMissingAction => '설정하기';

  @override
  String get tavernErrorBadKey => 'API 키가 올바르지 않아요. 설정에서 다시 확인해 주세요';

  @override
  String get tavernErrorBusy => '모델이 지금 바빠요. 잠시 후 다시 시도해 주세요';

  @override
  String get tavernErrorNetwork => '연결할 수 없어요. 네트워크를 확인한 뒤 다시 시도해 주세요';

  @override
  String get tavernErrorTooLong => '대화가 너무 길어 모델의 컨텍스트 한도를 넘었어요';

  @override
  String get tavernCutShort => '답변 길이 상한에 도달했어요. 바로 \'이어 쓰기\'를 누르거나 프리셋에서 상한을 늘려 주세요.';

  @override
  String get tavernFiltered => '답변의 일부가 콘텐츠 필터에 의해 차단되었어요.';

  @override
  String get tavernErrorBalance => 'DeepSeek 계정 잔액이 부족해요. 충전한 뒤 다시 시도해 주세요';

  @override
  String get tavernErrorParameters => '모델이 이번 요청의 매개변수를 받아들이지 않았어요';

  @override
  String tavernErrorParametersDetail(String detail) {
    return '모델이 이번 요청의 매개변수를 받아들이지 않았어요: $detail';
  }

  @override
  String tavernErrorDetail(String detail) {
    return '오류가 발생했어요: $detail';
  }

  @override
  String get tavernSettings => '태번 설정';

  @override
  String get tavernSettingsModel => '모델';

  @override
  String get tavernModelFlash => 'Flash';

  @override
  String get tavernModelPro => 'V4 Pro';

  @override
  String get tavernThinking => '추론';

  @override
  String get tavernThinkingSubtitle => '답변하기 전에 먼저 생각해요';

  @override
  String get tavernApiKey => 'DeepSeek API 키';

  @override
  String get tavernApiKeySet => '입력됨';

  @override
  String get tavernApiKeyMissing => '미입력';

  @override
  String get tavernDeleteChat => '대화 삭제';

  @override
  String get tavernDeleteChatTitle => '이 대화를 삭제할까요?';

  @override
  String get tavernDeleteChatMessage => '삭제하면 되돌릴 수 없어요.';

  @override
  String tavernDeleteFromTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '이 메시지 $count개를 삭제할까요?',
      one: '이 메시지를 삭제할까요?',
    );
    return '$_temp0';
  }

  @override
  String get tavernDeleteFromMessage => '이 메시지부터 최신 메시지까지(대체 답변과 분기 포함) 모두 영구 삭제되며 되돌릴 수 없어요.';

  @override
  String get tavernSwitchedBranch => '다른 분기로 전환했어요';

  @override
  String get tavernUndo => '실행 취소';

  @override
  String get tavernSettingsDisplay => '표시';

  @override
  String get tavernPresets => '프리셋';

  @override
  String get tavernPresetImport => '프리셋 가져오기';

  @override
  String get tavernPresetStDefault => 'SillyTavern 기본 프리셋';

  @override
  String get tavernPresetStDefaultNote => '프리셋을 선택하지 않았을 때 사용해요';

  @override
  String get tavernPresetDefault => '기본';

  @override
  String get tavernPresetSetDefault => '기본값으로 설정';

  @override
  String get tavernPresetUnsetDefault => '기본값 해제';

  @override
  String get tavernPresetExport => '프리셋 내보내기';

  @override
  String get tavernPresetDelete => '프리셋 삭제';

  @override
  String tavernPresetDeleteTitle(String name) {
    return '프리셋 \'$name\'을(를) 삭제할까요?';
  }

  @override
  String get tavernPresetDeleteMessage => '이 프리셋을 쓰던 대화는 기본 프리셋으로 바뀌어요. 삭제하면 되돌릴 수 없어요.';

  @override
  String tavernPresetImported(String name) {
    return '\'$name\'을(를) 가져왔어요';
  }

  @override
  String tavernPresetImportedWithIssues(String name, int count) {
    return '\'$name\'을(를) 가져왔어요 (안내 $count건)';
  }

  @override
  String tavernPresetImportFailed(String reason) {
    return '가져오지 못했어요: $reason';
  }

  @override
  String get tavernPresetNotText => '텍스트 파일이 아니에요';

  @override
  String get tavernPresetsEmptyMessage => 'SillyTavern 프리셋 JSON 또는 dsh-preset-enhance 공유 팩을 가져올 수 있어요.';

  @override
  String get tavernPresetEnvelope => '공유 팩';

  @override
  String tavernPresetCount(int count) {
    return '$count개';
  }

  @override
  String get tavernRegex => '정규식';

  @override
  String get tavernRegexImport => '정규식 가져오기';

  @override
  String get tavernRegexOn => '켜짐';

  @override
  String get tavernRegexOff => '꺼짐';

  @override
  String get tavernRegexEnable => '켜기';

  @override
  String get tavernRegexDisable => '끄기';

  @override
  String get tavernRegexExport => '정규식 내보내기';

  @override
  String get tavernRegexDelete => '정규식 삭제';

  @override
  String tavernRegexDeleteTitle(String name) {
    return '정규식 \'$name\'을(를) 삭제할까요?';
  }

  @override
  String tavernRegexImported(int count) {
    return '정규식 스크립트 $count개를 가져왔어요';
  }

  @override
  String get tavernRegexIncompatible => '여기서는 실행할 수 없어 건너뛰었어요';

  @override
  String get tavernRegexEmpty => '아직 전역 정규식이 없어요';

  @override
  String get tavernRegexEmptyMessage => 'SillyTavern에서 내보낸 정규식 JSON을 한 개 또는 묶음으로 가져올 수 있어요';

  @override
  String get tavernRegexUnnamed => '이름 없음';

  @override
  String tavernRegexCount(int count) {
    return '$count개';
  }

  @override
  String get tavernLorebooks => '로어북';

  @override
  String get tavernLorebookImport => '로어북 가져오기';

  @override
  String get tavernLorebookGlobal => '전역';

  @override
  String get tavernLorebookBindGlobal => '모든 대화에 적용';

  @override
  String get tavernLorebookUnbindGlobal => '모든 대화 적용 해제';

  @override
  String get tavernLorebookExport => '로어북 내보내기';

  @override
  String get tavernLorebookDelete => '로어북 삭제';

  @override
  String tavernLorebookDeleteTitle(String name) {
    return '로어북 \'$name\'을(를) 삭제할까요?';
  }

  @override
  String get tavernLorebookDeleteMessage => '연결된 곳에서는 건너뛰며, 삭제하면 되돌릴 수 없어요.';

  @override
  String tavernLorebookImported(String name, int count) {
    return '\'$name\' 가져오기 완료 ($count개 항목)';
  }

  @override
  String get tavernLorebooksEmpty => '아직 독립 로어북이 없어요';

  @override
  String get tavernLorebooksEmptyMessage => 'SillyTavern에서 내보낸 로어북 JSON을 가져올 수 있어요';

  @override
  String tavernLorebookCount(int count) {
    return '$count권';
  }

  @override
  String get tavernPresetEdit => '프리셋 편집';

  @override
  String get tavernPresetParams => '매개변수';

  @override
  String get tavernPresetPrompts => '프롬프트 (전송 순서대로)';

  @override
  String get tavernPresetMarker => '자리 표시자';

  @override
  String get tavernPresetPromptsEmpty => '이 프리셋에는 프롬프트 순서가 없어 전송 시 SillyTavern 기본 순서를 사용해요.';

  @override
  String get tavernReport => '가져오기 검사';

  @override
  String get tavernVerdictUsable => '사용 가능';

  @override
  String get tavernVerdictPartial => '일부 사용 가능';

  @override
  String get tavernVerdictPreserve => '보존만 함, 실행 안 함';

  @override
  String tavernReportChecked(String time) {
    return '$time 검사됨';
  }

  @override
  String get tavernReportStale => '항목이 수정되어 이 검사 결과는 오래되었어요';

  @override
  String get tavernReportRecheck => '다시 검사';

  @override
  String get tavernReportNone => '아직 검사 기록이 없어요';

  @override
  String get tavernReportNoneMessage => '검사 기능이 추가되기 전에 가져온 항목이에요. 지금 검사해 보세요.';

  @override
  String get tavernReportCheckNow => '지금 검사';

  @override
  String get tavernReportRender0 => '권장 표시 방식: 기본 텍스트';

  @override
  String get tavernReportRender1 => '권장 표시 방식: 메시지 내 웹페이지';

  @override
  String get tavernReportRender2 => '권장 표시 방식: 전체 페이지 캔버스';

  @override
  String get tavernReportCounts => '포함된 항목';

  @override
  String get tavernReportFindings => '미실행 또는 확인이 필요한 항목';

  @override
  String get tavernReportNoFindings => '확인할 항목이 없어요';

  @override
  String get tavernPresetForChat => '이 대화의 프리셋';

  @override
  String get tavernPresetFollow => '기본값 따름';

  @override
  String tavernPresetFollowDefault(String name) {
    return '기본값 따름 ($name)';
  }

  @override
  String get tavernPresetPickerEmpty => '라이브러리 › 프리셋에서 가져오면 이 대화에 다른 프리셋을 쓸 수 있어요.';

  @override
  String get tavernSectionShelf => '책장';

  @override
  String get tavernSectionChats => '대화';

  @override
  String get tavernSectionLibrary => '라이브러리';

  @override
  String get tavernSectionMe => '내 정보';

  @override
  String get tavernNoChats => '아직 대화가 없어요';

  @override
  String get tavernNoChatsMessage => '책장에서 캐릭터를 골라 첫 이야기를 시작해 보세요.';

  @override
  String get tavernSettingsGeneration => '생성';

  @override
  String get tavernMaxContext => '컨텍스트 상한';

  @override
  String get tavernMaxReply => '답변 상한';

  @override
  String get tavernTemperature => '온도';

  @override
  String get tavernGenerationNote =>
      '컨텍스트가 길수록 더 오래 기억하지만 턴당 비용도 늘어나요(단위: 토큰). 여기서는 기본 프리셋을 수정하며, 별도 프리셋을 쓰는 대화에는 영향이 없어요.';

  @override
  String get tavernLayout => '레이아웃';

  @override
  String get tavernLayoutBubble => '말풍선';

  @override
  String get tavernLayoutNovel => '소설';

  @override
  String get tavernYou => '나';

  @override
  String get tavernSearchHint => '캐릭터, 제작자, 태그 검색';

  @override
  String get tavernAllTags => '전체';

  @override
  String get tavernNoMatch => '일치하는 캐릭터가 없어요';

  @override
  String get tavernLayoutVisualNovel => '비주얼 노벨';

  @override
  String get tavernCharacterDetails => '캐릭터 상세';

  @override
  String get tavernChatLayout => '이 대화의 레이아웃';

  @override
  String get tavernFollowSettings => '태번 설정 따름';

  @override
  String get tavernLog => '대화 로그';

  @override
  String get tavernEditCharacter => '캐릭터 편집';

  @override
  String get tavernNameNeeded => '이름을 입력해 주세요';

  @override
  String get tavernFieldsBasics => '기본 정보';

  @override
  String get tavernFieldNickname => '별명';

  @override
  String get tavernFieldNicknameHelp => '입력하면 대화에서 캐릭터를 이 이름으로 불러요';

  @override
  String get tavernFieldTags => '태그';

  @override
  String get tavernFieldTagsHelp => '쉼표로 구분하세요';

  @override
  String get tavernFieldCreator => '제작자';

  @override
  String get tavernFieldVersion => '버전';

  @override
  String get tavernFieldDescription => '설명';

  @override
  String get tavernFieldPersonality => '성격';

  @override
  String get tavernFieldScenario => '시나리오';

  @override
  String tavernGreetingNumber(int n) {
    return '첫 인사 $n';
  }

  @override
  String get tavernFieldGreetingsNote => '새 대화는 이 중 원하는 첫 인사로 시작할 수 있어요.';

  @override
  String get tavernAddGreeting => '첫 인사 추가';

  @override
  String get tavernMoreFields => '추가 필드';

  @override
  String get tavernMoreFieldsSubtitle => '예시 대화, 시스템 프롬프트, 대화 후 지시';

  @override
  String get tavernFieldExamples => '예시 대화';

  @override
  String get tavernFieldExamplesHelp => '각 예시는 <START> 줄로 시작하세요';

  @override
  String get tavernFieldPrompts => '프롬프트';

  @override
  String get tavernFieldPromptsNote => '입력하면 프리셋의 해당 부분을 대체하고, 비워 두면 프리셋 값을 써요.';

  @override
  String get tavernFieldSystemPrompt => '시스템 프롬프트';

  @override
  String get tavernFieldPostHistory => '대화 후 지시';

  @override
  String get tavernFieldNotesNote => '카드를 보는 사람에게만 보이며 모델에는 전송되지 않아요.';

  @override
  String tavernEditKeeps(int count) {
    return '카드에 여기서 편집할 수 없는 추가 항목이 $count개 있어요(로어북, 확장 등). 저장 시 그대로 보존되며 기존 대화에는 영향이 없어요.';
  }

  @override
  String get tavernEditKeepsChats => '저장해도 기존 대화는 바뀌지 않아요.';

  @override
  String get tavernPersonas => '페르소나';

  @override
  String get tavernPersona => '페르소나';

  @override
  String get tavernPersonaNew => '새 페르소나';

  @override
  String get tavernPersonasEmpty => '아직 페르소나가 없어요';

  @override
  String get tavernPersonasEmptyMessage => '페르소나는 이야기 속 당신의 역할이에요. 이름과 간단한 소개를 적어 두면 캐릭터가 당신을 알아봐요.';

  @override
  String get tavernPersonasNote => '길게 누르면 기본값으로 설정하거나 삭제할 수 있어요';

  @override
  String get tavernPersonaUnsetDefault => '기본값 해제';

  @override
  String get tavernPersonaSetDefault => '기본 페르소나로 설정';

  @override
  String tavernPersonaDeleteTitle(String name) {
    return '\'$name\'을(를) 삭제할까요?';
  }

  @override
  String get tavernPersonaDeleteMessage => '이 페르소나를 쓰던 대화는 기본 페르소나로 바뀌며, 이미 작성된 내용은 유지돼요.';

  @override
  String get tavernPersonaEdit => '페르소나 편집';

  @override
  String get tavernPersonaPickAvatar => '프로필 사진 변경';

  @override
  String get tavernPersonaRemoveAvatar => '프로필 사진 제거';

  @override
  String get tavernPersonaAvatarFailed => '이 이미지를 사용할 수 없어요';

  @override
  String get tavernPersonaNameHint => '캐릭터가 나를 부를 이름';

  @override
  String get tavernPersonaDescriptionHelp => '내가 누구인지, 어떤 모습인지, 캐릭터와의 관계';

  @override
  String get tavernPersonaDescriptionHint => '예: 마을에 새로 온 의사. 말수가 적고 늘 낡은 가죽 가방을 들고 다녀요.';

  @override
  String get tavernPersonaDefaultSubtitle => '별도 페르소나를 고르지 않은 대화에 사용해요';

  @override
  String get tavernPersonaDelete => '페르소나 삭제';

  @override
  String get tavernPersonaNone => '페르소나 없음';

  @override
  String tavernPersonaAs(String name) {
    return '\'$name\' 페르소나로';
  }

  @override
  String get tavernPersonaForChat => '이 대화에서의 내 역할';

  @override
  String get tavernPersonaFollowDefault => '기본값 따름';

  @override
  String get tavernPersonasManage => '페르소나 관리';

  @override
  String get tavernSettingsYou => '나';

  @override
  String get tavernDefaultPersona => '기본 페르소나';

  @override
  String get tavernPersonaNotSet => '미설정';

  @override
  String get tavernLibraryNone => '없음';

  @override
  String get tavernFieldName => '이름';

  @override
  String get tavernOpenFailed => '태번을 열지 못했어요';

  @override
  String get tavernOpenFailedMessage => '태번 데이터를 열지 못했어요. 먼저 다시 시도해 보시고, 계속 안 되면 앱을 재시작해 주세요.';

  @override
  String get tavernExportPng => '캐릭터 카드 내보내기 (PNG)';

  @override
  String get tavernExportPngSubtitle => 'SillyTavern 등 다른 태번에서도 가져올 수 있어요';

  @override
  String get tavernExportJson => 'JSON으로 내보내기';

  @override
  String get tavernExportFailed => '이 카드를 내보내지 못했어요';

  @override
  String get tavernInspectTitle => '이번 턴에 전송된 내용';

  @override
  String get tavernInspectMenu => '전송된 내용 보기';

  @override
  String get tavernInspectLatest => '이전 턴에 전송된 내용';

  @override
  String get tavernInspectNone => '이 메시지의 기록이 없어요';

  @override
  String get tavernInspectNoneMessage => '첫 인사, 엔진 연결 전 메시지, 예시 답변에는 검사 기록이 남지 않아요.';

  @override
  String get tavernInspectSummary => '요약';

  @override
  String get tavernInspectKind => '유형';

  @override
  String get tavernTurnSend => '전송';

  @override
  String get tavernTurnImpersonate => '대신 쓰기';

  @override
  String get tavernInspectStatus => '결과';

  @override
  String get tavernInspectPreparing => '준비 중';

  @override
  String get tavernInspectReady => '전송됨';

  @override
  String get tavernInspectCompleted => '완료';

  @override
  String get tavernInspectFailed => '실패';

  @override
  String get tavernInspectPrompt => '프롬프트';

  @override
  String tavernTokens(int count) {
    return '$count 토큰';
  }

  @override
  String tavernTokensAbout(int count) {
    return '약 $count 토큰';
  }

  @override
  String get tavernInspectBudget => '남은 컨텍스트 예산';

  @override
  String get tavernInspectUsage => '모델이 보고한 사용량';

  @override
  String get tavernInspectNoUsage => '보고 없음';

  @override
  String tavernInspectUsageValue(int prompt, int hit, int completion) {
    return '입력 $prompt (캐시 $hit) · 출력 $completion';
  }

  @override
  String get tavernInspectCost => '예상 비용';

  @override
  String get tavernInspectCostPeak => 'DeepSeek 공식 요금 기준, 피크 시간대';

  @override
  String get tavernInspectCostOffPeak => 'DeepSeek 공식 요금 기준, 할인 시간대(반값)';

  @override
  String tavernInspectSegments(int count) {
    return '전송된 $count개 구간';
  }

  @override
  String get tavernInspectSegmentsNote => '전송된 순서대로예요. 탭해서 전체 내용을 보고 길게 눌러 복사할 수 있어요.';

  @override
  String tavernInspectWorld(int count) {
    return '로어북 $count개 항목 일치';
  }

  @override
  String tavernInspectWorldKey(String key) {
    return '키워드 \'$key\'';
  }

  @override
  String tavernInspectExcluded(int count) {
    return '제외된 $count개 구간';
  }

  @override
  String get tavernExcludeDisabled => '꺼짐';

  @override
  String get tavernExcludeTrigger => '이 생성 유형에 해당 없음';

  @override
  String get tavernExcludeHidden => '모델에서 숨김';

  @override
  String get tavernExcludeSystem => '시스템 메시지';

  @override
  String get tavernExcludeHistoryBudget => '컨텍스트 예산 초과';

  @override
  String get tavernExcludeExampleBudget => '예시 예산 초과';

  @override
  String get tavernRoleSystem => '시스템';

  @override
  String get tavernRoleUser => '나';

  @override
  String get tavernRoleCharacter => '캐릭터';

  @override
  String get tavernSourcePreset => '프리셋';

  @override
  String get tavernSourceCard => '캐릭터 카드';

  @override
  String get tavernSourceWorld => '로어북';

  @override
  String get tavernSourcePersona => '페르소나';

  @override
  String get tavernSourceHistory => '대화';

  @override
  String get tavernSourceControl => '제어';

  @override
  String get tavernWriteForMe => '대신 써 줘';

  @override
  String get tavernHide => '모델에서 숨기기';

  @override
  String get tavernUnhide => '모델에 표시하기';

  @override
  String get tavernHiddenFromModel => '모델이 이 메시지를 볼 수 없어요';

  @override
  String get tavernTrySample => '샘플 카드 체험하기';

  @override
  String get tavernImportChats => '채팅 기록 가져오기';

  @override
  String get tavernImportChatsSubtitle => 'SillyTavern .jsonl 파일을 한 번에 여러 개 선택할 수 있어요';

  @override
  String get tavernOnlyJsonl => '.jsonl 채팅 기록 파일만 가져올 수 있어요';

  @override
  String tavernImportChatsFailed(String detail) {
    return '가져오지 못했어요: $detail';
  }

  @override
  String tavernImportedChats(int count) {
    return '대화 $count개를 가져왔어요';
  }

  @override
  String get tavernImportNoticesTitle => '가져오기 안내';

  @override
  String get tavernExportChat => '채팅 기록 내보내기';

  @override
  String get tavernExportChatFailed => '이 대화를 내보내지 못했어요';

  @override
  String get tavernLorebook => '로어북';

  @override
  String get tavernLorebookSubtitle => '카드에 포함된 항목';

  @override
  String tavernLorebookEntries(int count) {
    return '$count개 항목';
  }

  @override
  String get tavernLorebookNote => '대화에서 키워드가 언급되면 해당 항목이 프롬프트에 들어가요. \'상시\' 항목은 매번 포함돼요.';

  @override
  String tavernLorebookKeys(String keys) {
    return '키워드: $keys';
  }

  @override
  String get tavernLorebookConstant => '상시';

  @override
  String get tavernLorebookOff => '꺼짐';

  @override
  String get tavernLorebookEmpty => '이 카드에는 로어북이 없어요';

  @override
  String get tavernImportFromFile => '파일에서 가져오기';

  @override
  String get tavernImportFromFileSubtitle => '캐릭터 카드, 프리셋, 로어북 등을 자동으로 인식해요';

  @override
  String get tavernImportFromLink => '링크에서 가져오기';

  @override
  String get tavernImportFromLinkSubtitle => 'Chub, RisuRealm 또는 카드 파일 링크';

  @override
  String get tavernLinkInvalid => '올바른 웹 주소가 아니에요';

  @override
  String get tavernLinkFailed => '다운로드하지 못했어요. 네트워크나 링크를 확인해 주세요';

  @override
  String tavernLinkStatus(int status) {
    return '다운로드하지 못했어요 (HTTP $status)';
  }

  @override
  String get tavernLinkIsPage =>
      '카드 파일이 아니라 웹페이지예요. Chub과 RisuRealm 캐릭터 페이지는 바로 붙여넣을 수 있고, 다른 사이트는 다운로드에서 .png 또는 .json 직접 링크를 복사해 주세요.';

  @override
  String get tavernLinkSiteMissing => '해당 사이트에 이 캐릭터가 없어요. 삭제되었거나 비공개일 수 있어요';

  @override
  String get tavernQuickReplies => '빠른 답장';

  @override
  String get tavernQuickRepliesEmpty => '아직 빠른 답장이 없어요';

  @override
  String get tavernQuickRepliesNote => '입력창 위에 표시돼요. 탭하면 바로 전송되고, 길게 누르면 입력창에 먼저 채워 수정할 수 있어요.';

  @override
  String get tavernQuickReplyAdd => '항목 추가';

  @override
  String get tavernQuickReplyHint => '예: *주변을 둘러보며 다른 사람이 있는지 살핀다*';

  @override
  String tavernQuickReplyCount(int count) {
    return '$count개';
  }

  @override
  String get tavernEditMessage => '메시지 편집';

  @override
  String get tavernBackground => '배경 이미지';

  @override
  String get tavernBackgroundNone => '없음';

  @override
  String get tavernBackgroundChange => '변경';

  @override
  String get tavernBackgroundRemove => '배경 이미지 제거';

  @override
  String get tavernDice => '주사위 굴리기';

  @override
  String get tavernDiceCount => '개수';

  @override
  String get tavernDiceModifier => '보정값';

  @override
  String get tavernDiceFewer => '주사위 1개 줄이기';

  @override
  String get tavernDiceMore => '주사위 1개 늘리기';

  @override
  String get tavernDiceModifierDown => '보정값 -1';

  @override
  String get tavernDiceModifierUp => '보정값 +1';

  @override
  String get tavernDiceRoll => '굴리기';

  @override
  String get tavernDiceAgain => '다시 굴리기';

  @override
  String get tavernDiceUse => '입력창에 넣기';

  @override
  String tavernDiceLine(String notation, int total, String working) {
    return '🎲 $notation 결과: $total$working';
  }

  @override
  String tavernDiceWorking(String working) {
    return ' ($working)';
  }

  @override
  String get tavernStorybook => '스토리북';

  @override
  String get tavernStorybookMenu => '스토리북으로 내보내기';

  @override
  String get tavernStorybookTitle => '제목';

  @override
  String tavernStorybookDefaultTitle(String name) {
    return '$name의 이야기';
  }

  @override
  String tavernStorybookByline(String character, String you) {
    return '$character & $you';
  }

  @override
  String get tavernStorybookWhole => '전체 이야기';

  @override
  String tavernStorybookWholeNote(int count) {
    return '총 $count줄이며, 숨긴 메시지는 제외돼요';
  }

  @override
  String get tavernStorybookEpub => '전자책 (EPUB)';

  @override
  String get tavernStorybookText => '일반 텍스트 (TXT)';

  @override
  String get tavernStorybookImage => '긴 이미지';

  @override
  String get tavernStorybookLatest => '최근 내용 포함';

  @override
  String tavernStorybookLines(int count) {
    return '$count줄';
  }

  @override
  String get tavernStorybookSave => '앨범에 저장';

  @override
  String get tavernStorybookShare => '긴 이미지 공유';

  @override
  String tavernStorybookEarlier(int count) {
    return '앞부분 $count줄은 이미지에 포함되지 않았어요. 전체 내용은 전자책으로 내보내세요.';
  }

  @override
  String tavernStorybookEarlierShort(int count) {
    return '… 이전에 $count줄 더 있음 …';
  }

  @override
  String get tavernStorybookMadeWith => 'DSH Go 태번으로 작성됨';

  @override
  String get tavernStorybookContents => '목차';

  @override
  String tavernStorybookChapter(int n) {
    return '제$n장';
  }

  @override
  String get tavernStorybookSaved => '앨범에 저장했어요';

  @override
  String get tavernStorybookFailed => '내보내지 못했어요. 다시 시도해 주세요';

  @override
  String get tavernLive2d => 'Live2D 모델';

  @override
  String get tavernLive2dSubtitle => '비주얼 노벨 레이아웃에서 카드 이미지를 대신해요';

  @override
  String get tavernLive2dNone => '미가져옴';

  @override
  String get tavernLive2dSet => '가져옴';

  @override
  String get tavernLive2dImported => '가져오기를 완료했어요. 비주얼 노벨 레이아웃으로 전환하면 볼 수 있어요.';

  @override
  String get tavernLive2dReplace => '다른 모델로 교체';

  @override
  String get tavernLive2dRemove => 'Live2D 모델 제거';

  @override
  String get tavernLive2dNoRuntime => '기기에 아직 Live2D 런타임이 없어요. 먼저 컴패니언 하우스에서 캐릭터를 설치하거나 전체 팩을 가져오세요.';

  @override
  String get tavernTextSize => '본문 글자 크기';

  @override
  String get tavernTextSmall => '작게';

  @override
  String get tavernTextMedium => '보통';

  @override
  String get tavernTextLarge => '크게';

  @override
  String get tavernTextHuge => '아주 크게';

  @override
  String get tavernLineHeight => '줄 간격';

  @override
  String get tavernLineTight => '좁게';

  @override
  String get tavernLineNormal => '보통';

  @override
  String get tavernLineLoose => '넓게';

  @override
  String get tavernReadingSample =>
      '*그녀가 도자기 컵을 당신 앞으로 밀어 놓았다. 난롯불이 그녀의 눈동자에서 잠시 흔들렸다.*\n\n\"이렇게 늦은 밤에도 길을 가시나요? 바깥 눈은 오늘 밤 그치지 않을 거예요. 갈 길이 바쁘시더라도 날이 밝길 기다리시는 편이 좋겠어요.\"';

  @override
  String get tavernPalette => '색상 테마';

  @override
  String get tavernPalettePlain => '기본';

  @override
  String get tavernPaletteEmber => '따뜻함';

  @override
  String get tavernPaletteOcean => '차가움';

  @override
  String get tavernPaletteRose => '로즈';

  @override
  String get tavernTextSpeed => '텍스트 출력 속도';

  @override
  String get tavernTextSlow => '느리게';

  @override
  String get tavernTextNormal => '보통';

  @override
  String get tavernTextFast => '빠르게';

  @override
  String get tavernTextInstant => '즉시';

  @override
  String get tavernVnAuto => '자동';

  @override
  String get tavernVnSkip => '건너뛰기';

  @override
  String get tavernStage => '무대';

  @override
  String get tavernStageSession => '현재 대화';

  @override
  String get tavernSessionUsing => '사용 중';

  @override
  String get tavernSessionLook => '외관';

  @override
  String get tavernSessionMore => '더 보기';

  @override
  String get tavernAudio => '음악 및 효과음';

  @override
  String get tavernAudioBgm => '배경 음악';

  @override
  String get tavernAudioAmbient => '효과음';

  @override
  String get tavernAudioNothing => '재생 중 아님';

  @override
  String get tavernAudioPlay => '재생';

  @override
  String get tavernAudioPause => '일시정지';

  @override
  String get tavernAudioMode => '재생 방식';

  @override
  String get tavernAudioModeOne => '한 곡 반복';

  @override
  String get tavernAudioModeAll => '목록 반복';

  @override
  String get tavernAudioModeShuffle => '랜덤';

  @override
  String get tavernAudioModeOnce => '한 번만';

  @override
  String get tavernAudioVolume => '볼륨';

  @override
  String get tavernAudioAllow => '캐릭터 카드 재생 허용';

  @override
  String get tavernAudioAdd => '배경 음악 추가';

  @override
  String get tavernAudioAddTitle => '배경 음악 링크';

  @override
  String get tavernAudioAddNote => '오디오 직접 URL(mp3, ogg 등)을 입력하면 현재 대화의 배경 음악 목록에 추가돼요.';

  @override
  String get tavernAudioAddConfirm => '추가';

  @override
  String get tavernAudioAddInvalid => 'http:// 또는 https://로 시작해야 해요';

  @override
  String get tavernStageState => '상태';

  @override
  String get tavernStageDirector => '디렉터';

  @override
  String get tavernStageTurn => '이번 턴';

  @override
  String get tavernStageStateEmpty => '이 카드에는 아직 상태가 없어요';

  @override
  String get tavernStageStateNote => '카드에 상태가 정의되어 있으면 호감도, 능력치, 소지품 등이 여기에 표시돼요.';

  @override
  String get tavernStageDirectorEmpty => '디렉터가 아직 작동하지 않았어요';

  @override
  String get tavernStageDirectorNote => '디렉터가 스토리를 읽고 다음 턴을 위한 힌트를 남기며, 입력창 위에 3가지 제안을 띄워 줘요.';

  @override
  String get tavernStageTurnNone => '아직 확인할 턴이 없어요';

  @override
  String get tavernStageTokensIn => '프롬프트';

  @override
  String get tavernStageCache => '캐시 적중';

  @override
  String get tavernStageTokensOut => '답변';

  @override
  String get tavernStageWorld => '이번 턴에 사용된 로어북';

  @override
  String get tavernStageWorldNone => '이번 턴에 발동된 항목이 없어요';

  @override
  String get tavernStageInspect => '전체 검사 보기';

  @override
  String get tavernLorebookNone => '없음';

  @override
  String get tavernLorebooksBound => '연결된 로어북';

  @override
  String get tavernLorebooksBoundCharacter => '이 캐릭터의 모든 대화에 적용돼요';

  @override
  String get tavernLorebooksBoundPersona => '이 페르소나를 쓰는 모든 대화에 적용돼요';

  @override
  String get tavernLorebookForChat => '이 대화의 로어북';

  @override
  String tavernLorebookForCharacter(String name) {
    return '\'$name\'의 로어북';
  }

  @override
  String tavernLorebookForPersona(String name) {
    return '\'$name\' 사용 시 로어북';
  }

  @override
  String get tavernLorebookChatNote => '이 대화에만 적용돼요. \'전역\' 로어북은 모든 대화에 적용돼요.';

  @override
  String get tavernLorebookCharacterNote => '이 캐릭터의 모든 대화에 적용되며, 카드 자체 로어북과 함께 사용돼요.';

  @override
  String get tavernLorebookPersonaNote => '이 페르소나를 사용할 때마다 모든 대화에 적용돼요.';

  @override
  String get tavernLorebookPickEmpty => '라이브러리에 아직 로어북이 없어요';

  @override
  String get tavernLorebookOpenLibrary => '라이브러리에서 가져오기';

  @override
  String get tavernLorebookMissing => '삭제된 로어북';

  @override
  String get tavernLorebookMissingSubtitle => '연결되어 있지만 생성 시 건너뛰어요. 끄면 연결이 해제돼요';

  @override
  String get tavernPresetOrder => '순서 변경';

  @override
  String get tavernPresetOrderNote => '오른쪽 손잡이를 드래그해서 순서를 바꾸세요. 프롬프트는 이 순서대로 전송되며, 끈 항목은 제자리에 남아요.';

  @override
  String get tavernPresetPromptOff => '꺼짐';

  @override
  String get tavernPrefill => '프리필';

  @override
  String get tavernPrefillOn => '이 문구로 답변 시작';

  @override
  String get tavernPrefillOnSubtitle => '모델이 이 문구 뒤를 이어서 작성해요';

  @override
  String get tavernPrefillText => '시작 문구';

  @override
  String get tavernPrefillTextEmpty => '아직 입력하지 않음';

  @override
  String get tavernPrefillTarget => '적용 위치';

  @override
  String get tavernPrefillContent => '본문';

  @override
  String get tavernPrefillReasoning => '추론';

  @override
  String get tavernPrefillNote => '\'추론\'은 추론이 켜져 있을 때만 적용되며, 아니면 본문에 들어가요. \'이어 쓰기\'에는 프리필을 쓰지 않아요.';

  @override
  String get tavernPresetPromptEmpty => '비어 있음';

  @override
  String tavernThinkingSeconds(int seconds) {
    return '$seconds초';
  }

  @override
  String tavernDeletedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '메시지 $count개를 삭제했어요', one: '메시지 1개를 삭제했어요');
    return '$_temp0';
  }

  @override
  String get tavernDeleteFromUndoable => '이 메시지부터 최신 메시지까지 대체 답변과 분기를 함께 삭제해요. 삭제 후 몇 초 동안 실행 취소할 수 있어요.';

  @override
  String get tavernUndoFailed => '실행 취소하지 못했어요';

  @override
  String get tavernShowUsage => '각 답변 아래에 사용량 및 비용 표시';

  @override
  String get tavernShowUsageSubtitle => '입력/출력 토큰을 표시하며, DeepSeek 모델은 공식 시간대별 요금으로 예상 비용을 함께 계산해요';

  @override
  String tavernUsageLine(int input, int output) {
    final intl.NumberFormat inputNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String inputString = inputNumberFormat.format(input);
    final intl.NumberFormat outputNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String outputString = outputNumberFormat.format(output);

    return '입력 $inputString · 출력 $outputString';
  }

  @override
  String tavernUsageLineCached(int input, int cached, int output) {
    final intl.NumberFormat inputNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String inputString = inputNumberFormat.format(input);
    final intl.NumberFormat cachedNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String cachedString = cachedNumberFormat.format(cached);
    final intl.NumberFormat outputNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String outputString = outputNumberFormat.format(output);

    return '입력 $inputString (캐시 적중 $cachedString) · 출력 $outputString';
  }

  @override
  String tavernUsageCost(String usd) {
    return '약 $usd';
  }

  @override
  String tavernUsageCostUnder(String usd) {
    return '$usd 미만';
  }

  @override
  String get tavernCostAlert => '턴당 비용 알림';

  @override
  String get tavernCostAlertSubtitle => '한 턴의 DeepSeek 공식 요금 추정치가 이 기준을 넘으면 입력창 위에 알려 줘요(다른 모델은 추정 안 함)';

  @override
  String get tavernCostAlertOff => '꺼짐';

  @override
  String tavernCostAlertNotice(String cost, String line) {
    return '이번 턴 비용($cost)이 알림 기준($line)을 넘었어요';
  }

  @override
  String get tavernSearchChat => '대화 내 검색';

  @override
  String get tavernSearchChatHint => '문장이나 단어 입력';

  @override
  String get tavernSearchChatIdle => '현재 대화의 모든 분기와 숨긴 메시지를 검색해요(추론 과정 제외). 결과를 탭하면 전체 내용을 볼 수 있어요.';

  @override
  String tavernSearchChatNone(String query) {
    return '\'$query\'에 대한 검색 결과가 없어요';
  }

  @override
  String tavernSearchChatFound(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count개 찾음, 최신순', one: '1개 찾음');
    return '$_temp0';
  }

  @override
  String get tavernDeleteOne => '이 메시지만 삭제';

  @override
  String get tavernDeleteOneTitle => '이 메시지만 삭제할까요?';

  @override
  String get tavernDeleteOneMessage => '뒤에 이어진 메시지는 그대로 남고 앞 메시지에 연결돼요. 이 삭제는 취소할 수 없어요.';

  @override
  String get tavernLorebookAdd => '항목 추가';

  @override
  String get tavernLorebookStart => '이 카드에는 아직 로어북이 없어요. 항목을 추가하면 키워드가 나올 때마다 설정을 모델에 자동으로 전달해요.';

  @override
  String get tavernLorebookEntryNew => '새 항목';

  @override
  String get tavernLorebookEntryEdit => '항목 편집';

  @override
  String get tavernLorebookFieldName => '항목 이름';

  @override
  String get tavernLorebookFieldNameHelp => '찾기 쉽게 나에게만 표시되며 모델에는 전송되지 않아요.';

  @override
  String get tavernLorebookFieldKeys => '키워드';

  @override
  String get tavernLorebookFieldKeysHelp => '대화에서 이 중 하나라도 나오면 내용이 프롬프트에 포함돼요. 쉼표로 구분하세요.';

  @override
  String get tavernLorebookFieldSecondary => '보조 키워드';

  @override
  String get tavernLorebookFieldSecondaryHelp => '입력하면 아래 \'보조 키워드 조건\'에 따라 한 번 더 확인한 뒤 포함해요.';

  @override
  String get tavernLorebookFieldContent => '내용';

  @override
  String get tavernLorebookFieldConstantSubtitle => '키워드 언급 여부와 관계없이 매번 포함해요';

  @override
  String get tavernLorebookFieldEnabled => '사용';

  @override
  String get tavernLorebookFieldPosition => '삽입 위치';

  @override
  String get tavernLorebookBeforeChar => '캐릭터 설정 앞';

  @override
  String get tavernLorebookAfterChar => '캐릭터 설정 뒤';

  @override
  String get tavernLorebookFieldOrder => '순서';

  @override
  String get tavernLorebookFieldOrderHelp => '숫자가 클수록 앞에 배치되고 먼저 포함돼요.';

  @override
  String get tavernLorebookEntryDelete => '이 항목 삭제';

  @override
  String tavernLorebookEntryDeleteTitle(String name) {
    return '항목 \'$name\'을(를) 삭제할까요?';
  }

  @override
  String get tavernLorebookEntryDeleteMessage => '이 항목이 카드에서 삭제되며 되돌릴 수 없어요.';

  @override
  String get tavernNarrator => '내레이션';

  @override
  String get tavernSendOptions => '다른 방식으로 보내기';

  @override
  String get tavernSendOnly => '답변 없이 전송만 하기';

  @override
  String get tavernNarrate => '내레이션으로 보내기';

  @override
  String get tavernSendFailed => '전송하지 못했어요';

  @override
  String get tavernStateVariables => '변수';

  @override
  String get tavernStateVariablesNote => '{{setvar}} 같은 매크로가 기록한 현재 메시지 시점의 변수예요. 항목을 탭해서 확인하거나 수정할 수 있어요.';

  @override
  String get tavernData => '데이터';

  @override
  String get tavernBackup => '태번 전체 백업';

  @override
  String get tavernBackupSubtitle => '캐릭터 카드, 대화, 프리셋, 로어북, 페르소나, 설정을 하나의 zip으로 묶어요';

  @override
  String get tavernBackingUp => '백업하는 중…';

  @override
  String tavernBackedUp(int count, String size) {
    return '백업 완료: 파일 $count개, $size';
  }

  @override
  String tavernBackupFailed(String error) {
    return '백업하지 못했어요: $error';
  }

  @override
  String get tavernRestore => '백업에서 복원';

  @override
  String get tavernRestoreSubtitle => '백업 파일로 현재 태번 데이터를 덮어써요';

  @override
  String get tavernRestoreTitle => '이 백업으로 현재 태번을 덮어쓸까요?';

  @override
  String get tavernRestoreMessage =>
      '현재의 모든 캐릭터, 대화, 프리셋, 설정이 백업 내용으로 덮어써져요(미리 백업해 두시는 것을 권장해요). 백업이 손상된 경우 기존 데이터는 바뀌지 않아요.';

  @override
  String get tavernRestoreAction => '복원';

  @override
  String get tavernRestoring => '복원하는 중…';

  @override
  String tavernRestored(int count) {
    return '복원 완료: 파일 $count개';
  }

  @override
  String tavernRestoreFailed(String error) {
    return '복원하지 못했어요. 기존 데이터는 유지되었어요: $error';
  }

  @override
  String get tavernLoreTest => '테스트';

  @override
  String get tavernLoreTestTitle => '로어북 테스트';

  @override
  String get tavernLoreTestInput => '테스트 문장';

  @override
  String get tavernLoreTestHint => '특정 항목이 발동되길 원하는 문장을 입력해 보세요';

  @override
  String get tavernLoreTestNote => '대화 기록, 스티키, 쿨다운은 제외하고 이 문장과 상시 항목만 테스트하며, 모델을 호출하지 않아요.';

  @override
  String tavernLoreTestHits(int count) {
    return '프롬프트에 포함될 항목 ($count)';
  }

  @override
  String get tavernLoreTestNone => '이 문장으로 발동되는 항목이 없어요.';

  @override
  String get tavernLoreTestOverflow => '로어북 예산을 초과해 뒤쪽 항목은 제외되었어요.';

  @override
  String tavernLoreTestFailed(String error) {
    return '테스트하지 못했어요: $error';
  }

  @override
  String tavernLoreReasonKeys(String keys) {
    return '키워드 $keys';
  }

  @override
  String get tavernLoreReasonSticky => '스티키 적용 중';

  @override
  String get tavernLoreReasonDecorator => '데코레이터';

  @override
  String tavernLoreAtDepth(int depth) {
    return '끝에서 $depth번째 메시지 위치';
  }

  @override
  String get tavernLoreNearNote => '작가 노트 옆';

  @override
  String get tavernLoreNearExamples => '예시 대화 옆';

  @override
  String get tavernLoreOutlet => '아울렛';

  @override
  String tavernLoreOrder(String order) {
    return '순서 $order';
  }

  @override
  String get tavernBranches => '분기';

  @override
  String get tavernBranchesNote =>
      '각 줄은 하나의 이어진 스토리이고, 들여쓰기된 줄은 위 줄 끝에서 갈라진 분기예요. 탭해서 전환하거나 이름을 바꿀 수 있고, 현재 분기가 아니면 삭제할 수 있어요.';

  @override
  String get tavernBranchesEmpty => '이 대화에는 아직 메시지가 없어요.';

  @override
  String tavernBranchCount(int count) {
    return '$count개';
  }

  @override
  String tavernBranchUntil(String text) {
    return '\'$text\'까지';
  }

  @override
  String get tavernBranchCurrent => '현재 보는 중';

  @override
  String get tavernBranchSwitch => '이 분기로 전환';

  @override
  String get tavernBranchSwitchSubtitle => '이 분기가 마지막으로 진행되던 곳부터 이어가요';

  @override
  String get tavernBranchName => '분기 이름 지정';

  @override
  String get tavernBranchRename => '이름 변경';

  @override
  String get tavernBranchNameHint => '예: 지하실 루트';

  @override
  String get tavernBranchNameCaption => '찾기 쉽게 나에게만 표시돼요. 비워 두면 이름이 지워져요.';

  @override
  String get tavernBranchSwitched => '이 분기로 전환했어요';

  @override
  String tavernBranchFailed(String error) {
    return '완료하지 못했어요: $error';
  }

  @override
  String get tavernCardTheme => '카드 자체 스타일 사용';

  @override
  String get tavernCardThemeSubtitle => '카드에 지정된 강조색, 이름 색상, 기본 레이아웃, 배경을 써요. 끄면 여기 설정을 따라요';

  @override
  String get tavernShelfSort => '정렬';

  @override
  String get tavernShelfOrderRecent => '최근 대화순';

  @override
  String get tavernShelfOrderName => '이름순';

  @override
  String get tavernShelfOrderImported => '최근 추가순';

  @override
  String get tavernFavorite => '즐겨찾기';

  @override
  String get tavernUnfavorite => '즐겨찾기 해제';

  @override
  String get tavernFavorited => '즐겨찾기됨';

  @override
  String get tavernChatSearchHint => '대화 검색: 캐릭터, 제목, 마지막 문장';

  @override
  String get tavernNoChatMatch => '일치하는 대화가 없어요';

  @override
  String get tavernCharacterTabChats => '대화';

  @override
  String get tavernCharacterTabCard => '설정';

  @override
  String get tavernCharacterTabSetup => '구성';

  @override
  String get tavernCharacterNoDefinition => '이 카드에는 작성된 설정이나 노트가 없어요.';

  @override
  String get tavernNovelIndent => '소설 레이아웃 문단 들여쓰기';

  @override
  String get tavernNovelIndentSubtitle => '책처럼 각 문단 첫머리를 두 칸 들여 써요';

  @override
  String get tavernShelfSelect => '선택';

  @override
  String tavernShelfPicked(int count) {
    return '$count개 선택됨';
  }

  @override
  String get tavernShelfExport => '선택한 캐릭터 카드 내보내기';

  @override
  String tavernDeleteCharactersTitle(int count) {
    return '이 캐릭터 $count명을 삭제할까요?';
  }

  @override
  String get tavernQuickRepliesAll => '전체';

  @override
  String get tavernQuickRepliesManage => '빠른 답장 관리';

  @override
  String tavernSpeakNext(String name) {
    return '$name에게 이어서 말하게 하기';
  }

  @override
  String get tavernSettingsConnection => '모델 및 연결';

  @override
  String get tavernDefaultPreset => '기본 프리셋';

  @override
  String get tavernDefaultPresetPick => '새 대화에 사용할 프리셋';

  @override
  String tavernGenerationInPreset(String name) {
    return '\'$name\' 매개변수 수정';
  }

  @override
  String tavernGenerationPresetNote(String name) {
    return '새 대화는 기본적으로 \'$name\' 프리셋을 써요. 컨텍스트, 답변 길이, 온도는 해당 프리셋에서 수정하세요. 별도 프리셋을 쓰는 대화에는 영향이 없어요.';
  }

  @override
  String get tavernStorage => '저장 공간';

  @override
  String get tavernStorageCounting => '계산 중…';

  @override
  String get tavernStorageCharacters => '캐릭터 카드';

  @override
  String get tavernStorageChats => '대화, 프리셋, 페르소나';

  @override
  String get tavernStorageLive2d => 'Live2D 모델';

  @override
  String get tavernStorageOther => '배경 이미지, 로어북, 정규식, 설정';

  @override
  String get tavernStorageNote => '모든 데이터는 이 기기에만 저장돼요. 기기를 바꾸거나 앱을 삭제하기 전에 \'태번 전체 백업\'을 해 두세요.';

  @override
  String get tavernDefaultPresetEmpty => '라이브러리 › 프리셋에서 가져오면 다른 프리셋으로 바꿀 수 있어요.';

  @override
  String tavernQuickRepliesAdded(int count) {
    return '빠른 답장 $count개를 추가했어요';
  }

  @override
  String tavernQuickRepliesAddedSkipped(int count, int skipped) {
    return '빠른 답장 $count개를 추가했어요. ST 슬래시 명령어 $skipped개는 제외했어요';
  }

  @override
  String get tavernImportChatNoName => '어느 캐릭터의 채팅 기록인지 적혀 있지 않아요. 해당 캐릭터 페이지에서 가져와 주세요';

  @override
  String tavernImportChatNoCharacter(String name) {
    return '책장에서 일치하는 단일 \'$name\' 캐릭터를 찾지 못했어요. 캐릭터 페이지에서 이 대화를 가져와 주세요';
  }

  @override
  String tavernImportedChatsTo(int count, String name) {
    return '\'$name\'에 대화 $count개를 가져왔어요';
  }

  @override
  String tavernImportUnknown(String name) {
    return '$name 파일 형식을 알 수 없어요';
  }

  @override
  String tavernImportFileFailed(String name, String reason) {
    return '$name 가져오기 실패: $reason';
  }

  @override
  String get tavernIslands => '메시지 내 웹페이지';

  @override
  String get tavernIslandsSubtitle => '카드의 HTML/스타일(상태창, 패널 등)을 독립 웹페이지로 렌더링해요. 끄면 일반 텍스트로 표시돼요';

  @override
  String get tavernSettingsSafety => '보안';

  @override
  String get tavernIslandNoScripts => '웹페이지에서 카드 스크립트 실행 안 함';

  @override
  String get tavernSPresetExternal => '프리셋 자체 SPreset 불러오기';

  @override
  String get tavernSPresetExternalSubtitle => '기본적으로 내장 SPreset을 쓰며 외부 스크립트를 불러오지 않아요. 켜면 프리셋 자체 소스를 불러와요';

  @override
  String get tavernIslandNoScriptsSubtitle => '카드에 포함된 JavaScript를 실행하지 않아요. 스크립트로 동작하는 상태창은 멈춰 있어요';

  @override
  String get tavernIslandOffline => '웹페이지 오프라인 유지';

  @override
  String get tavernIslandOfflineSubtitle => '카드 안에 포함된 이미지와 글꼴만 사용하며 인터넷에서 아무것도 불러오지 않아요';

  @override
  String get tavernSessionUsage => '현재 대화 사용량';

  @override
  String tavernSessionUsageNote(int count) {
    return '현재 분기의 답변 $count개 합계예요. 교체된 대체 답변은 포함되지 않아요';
  }

  @override
  String get tavernSessionUsageNone => '아직 모델이 사용량을 보고하지 않았어요';

  @override
  String tavernSessionUsageCost(String usd) {
    return '약 $usd (DeepSeek 공식 피크/할인 요금 기준 추정치예요. 종일 할인되는 공휴일에는 실제보다 약간 높게 추정될 수 있어요)';
  }

  @override
  String tavernStageCost(String usd) {
    return '약 $usd (DeepSeek 공식 요금 기준 추정)';
  }

  @override
  String tavernSessionUsageUnpriced(int count) {
    return '답변 $count개에 쓰인 모델이 요금표에 없어 비용에 포함되지 않았어요';
  }

  @override
  String get tavernComposerNoKey => '모델을 설정하면 시작할 수 있어요';

  @override
  String get tavernWriteOwn => '캐릭터 직접 만들기';

  @override
  String get tavernWriteOwnSubtitle => '빈 카드에서 시작하기';

  @override
  String get tavernNewCharacterName => '새 캐릭터';

  @override
  String get tavernSearchGoTo => '대화에서 이 메시지로 이동';

  @override
  String get tavernBookmarks => '북마크';

  @override
  String get tavernBookmarkAdd => '북마크 추가';

  @override
  String get tavernBookmarkRemove => '북마크 해제';

  @override
  String get tavernBookmarkAdded => '북마크를 추가했어요. 무대 › 현재 대화 › 북마크에서 확인할 수 있어요';

  @override
  String get tavernBookmarkRemoved => '북마크를 해제했어요';

  @override
  String get tavernBookmarksEmpty => '아직 북마크가 없어요';

  @override
  String get tavernBookmarksEmptyMessage => '메시지를 길게 눌러 \'북마크 추가\'를 선택하세요';

  @override
  String get tavernBookmarkGone => '해당 메시지가 이미 삭제되어 북마크도 제거했어요';

  @override
  String get tavernUsageStats => '사용량 통계';

  @override
  String get tavernUsageStatsSubtitle => '각 대화가 사용한 토큰 수와 예상 비용을 확인해요';

  @override
  String get tavernUsageAllNote => '모든 대화의 현재 분기 답변 합계예요. 교체된 대체 답변은 포함되지 않아요';

  @override
  String tavernUsageChatReplies(int count, String completion) {
    return '답변 $count개 · 출력 $completion';
  }

  @override
  String get tavernSlashNoReply => '아직 이 작업을 적용할 답변이 없어요';

  @override
  String get tavernRegexTest => '테스트';

  @override
  String get tavernRegexTestFind => '찾을 내용';

  @override
  String get tavernRegexTestReplace => '바꿀 내용';

  @override
  String get tavernRegexTestInput => '테스트 텍스트';

  @override
  String get tavernRegexTestHint => '답변 문장을 붙여넣어 테스트해 보세요';

  @override
  String get tavernRegexTestNote => '적용 범위나 켜짐 여부와 관계없이 이 기기에서만 테스트하며, 모델을 호출하지 않아요.';

  @override
  String get tavernRegexTestMacros => '{{char}} 같은 매크로는 여기서 치환되지 않고 문자 그대로 적용돼요.';

  @override
  String get tavernRegexTestNone => '일치하는 부분이 없어 원문 그대로예요';

  @override
  String tavernRegexTestResult(int count) {
    return '치환 결과 ($count건)';
  }

  @override
  String tavernRegexTestFailed(String reason) {
    return '테스트하지 못했어요: $reason';
  }

  @override
  String get tavernStateNote => '현재 메시지 시점의 상태예요. 항목을 탭해서 확인하거나 수정할 수 있으며, 변경 사항은 이 메시지와 함께 되돌아가요.';

  @override
  String get tavernStatePreview => '아직 기록이 없어요. 아래는 초기값이에요.';

  @override
  String get tavernStateChanged => '변경됨';

  @override
  String get tavernStateHidden => '스포일러 · 탭해서 보기';

  @override
  String get tavernStateWhole => '전체';

  @override
  String get tavernStateEdit => '수정';

  @override
  String get tavernStateEditText => '이 텍스트는 입력한 그대로 저장돼요';

  @override
  String get tavernStateEditJson => 'JSON 형식으로 입력: 숫자, true / false, \"따옴표 텍스트\", […], {…}';

  @override
  String get tavernStateEditBad => '올바른 JSON 형식이 아니라 변경되지 않았어요';

  @override
  String get tavernStateEditSaved => '수정했어요';

  @override
  String get tavernStateEditSame => '값이 바뀌지 않았어요';

  @override
  String tavernStateEditRefused(String reason) {
    return '수정하지 못했어요: $reason';
  }

  @override
  String get tavernDirectorAuto => '자동 디렉터';

  @override
  String get tavernDirectorAutoNote => '이 대화에만 적용돼요. 몇 턴마다 모델을 한 번 더 호출하므로 사용량이 조금 늘어나요.';

  @override
  String get tavernDirectorRun => '디렉터에게 물어보기';

  @override
  String get tavernDirectorRunning => '디렉터가 생각하는 중…';

  @override
  String get tavernDirectorBeat => '다음 전개';

  @override
  String get tavernDirectorSuggestions => '이런 행동은 어때요…';

  @override
  String get tavernDirectorSuggestionsNote => '항목을 탭하면 입력창에 들어가요';

  @override
  String get tavernDirectorNotes => '디렉터 노트';

  @override
  String get tavernDirectorStale => '이전 전개를 기준으로 작성되어 참고용으로만 보세요.';

  @override
  String tavernDirectorFailed(String reason) {
    return '이전 시도에 실패했어요: $reason';
  }

  @override
  String tavernDirectorRunFailed(String reason) {
    return '실행하지 못했어요: $reason';
  }

  @override
  String get tavernBranchHere => '여기서 분기 만들기';

  @override
  String get tavernBranchedHere => '이 메시지로 돌아왔어요. 이후 내용은 \'분기\'에 남아 있어요';

  @override
  String get tavernBranchHereFailed => '이 메시지로 돌아가지 못했어요';

  @override
  String tavernStateItems(int count) {
    return '$count개 항목';
  }

  @override
  String get tavernStateSearch => '변수 검색';

  @override
  String get tavernStateNoMatch => '일치하는 항목이 없어요';

  @override
  String get tavernRuns => '백그라운드 기록';

  @override
  String get tavernRunsNote => '상태 변경, 디렉터 실행, 카드 이벤트, 스토리 진행 로그를 기록해요(최신순, 최대 100건). 탭하면 상세 내용을 볼 수 있어요.';

  @override
  String get tavernRunsEmpty => '아직 기록이 없어요';

  @override
  String get tavernRunsEmptyMessage => '상태를 수정하거나 디렉터가 실행되면 여기에 기록돼요.';

  @override
  String get tavernRunUser => '내 수정';

  @override
  String get tavernRunModel => '모델 수정';

  @override
  String get tavernRunRules => '카드 규칙';

  @override
  String get tavernRunStopped => '턴 중단됨';

  @override
  String get tavernRunDirector => '디렉터';

  @override
  String get tavernRunDirectorFailed => '디렉터 실패';

  @override
  String get tavernRunEvent => '카드 이벤트';

  @override
  String get tavernRunStory => '스토리';

  @override
  String get tavernRunSecret => '비밀';

  @override
  String get tavernRunNotKept => '미적용';

  @override
  String get tavernRunGone => '해당 메시지 삭제됨';

  @override
  String tavernRunMore(int count) {
    return '외 $count건';
  }

  @override
  String get tavernInspectCache => '캐시';

  @override
  String get tavernInspectCacheKept => '이전 턴과 앞부분이 같아요';

  @override
  String tavernInspectCacheBroken(int index) {
    return '$index번째 구간부터 달라졌어요';
  }

  @override
  String tavernInspectCacheMiss(int tokens) {
    return '이 구간부터 약 $tokens 토큰이 캐시에 적중하지 않았어요(앞부분은 이전 턴과 동일). 앞쪽 로어북 항목이 바뀌었을 가능성이 커요.';
  }

  @override
  String get tavernInspectCacheBreak => '여기서 캐시가 끊겼어요';

  @override
  String get tavernPaletteSt => 'ST';

  @override
  String tavernStTheme(String name) {
    return 'ST 테마: $name';
  }

  @override
  String get tavernStThemeNote => '색상 테마에서 \'ST\'를 선택하면 대사 따옴표와 *행동*에 이 테마의 색상을 써요. 대비가 너무 낮으면 자동으로 조정해요.';

  @override
  String get tavernStThemeImport => 'ST 테마 가져오기';

  @override
  String get tavernStThemeImportNote => 'SillyTavern에서 내보낸 테마 파일에서 따옴표, 기울임꼴 색상과 사용자 지정 CSS를 가져와요.';

  @override
  String get tavernStThemeCss => '사용자 지정 CSS 사용';

  @override
  String get tavernStThemeCssSubtitle => '\'ST\' 색상 테마에서 전체 페이지 캔버스에 적용해 기본 스타일을 덮어써요. 레이아웃이 깨지면 끄면 되고, 색상은 그대로 남아요.';

  @override
  String get tavernStThemeRemove => '제거';

  @override
  String tavernStThemeImported(String name) {
    return 'ST 테마 \'$name\' 색상으로 변경했어요';
  }

  @override
  String tavernStThemeNoColors(String name) {
    return '\'$name\'에 사용할 수 있는 따옴표/기울임꼴 색상이나 사용자 지정 CSS가 없어요';
  }

  @override
  String get tavernPromptContent => '내용';

  @override
  String get tavernPromptRole => '화자 역할';

  @override
  String get tavernPromptRoleSystem => '시스템';

  @override
  String get tavernPromptRoleUser => '사용자';

  @override
  String get tavernPromptRoleAssistant => '어시스턴트';

  @override
  String get tavernPromptPosition => '위치';

  @override
  String get tavernPromptRelative => '순서대로';

  @override
  String get tavernPromptInChat => '대화 중';

  @override
  String get tavernPromptDepth => '깊이';

  @override
  String tavernPromptDepthNote(int depth) {
    return '끝에서 $depth번째 메시지 앞에 삽입해요(0은 맨 끝). ST의 \'채팅 내\'와 같아요.';
  }

  @override
  String get tavernPromptRelativeNote => '프리셋 순서에 맞춰 배치해요. ST의 \'상대 위치\'와 같아요.';

  @override
  String tavernPromptPlace(int depth) {
    return '대화 중 · 깊이 $depth';
  }

  @override
  String get tavernPromptOrder => '같은 깊이 내 순서';

  @override
  String get tavernPromptOrderNote => '같은 깊이에 여러 항목이 있을 때 숫자가 작을수록 앞에 와요(기본값 100).';

  @override
  String get tavernPromptForbid => '캐릭터 카드 덮어쓰기 금지';

  @override
  String get tavernPromptForbidMain => '캐릭터 카드의 시스템 프롬프트가 이 항목을 대체하지 못하게 해요.';

  @override
  String get tavernPromptForbidJailbreak => '캐릭터 카드의 대화 후 지시가 이 항목을 대체하지 못하게 해요.';

  @override
  String get tavernLoreCommon => '일반';

  @override
  String get tavernLoreMore => '더 보기';

  @override
  String get tavernLorePosAnTop => '작가 노트 앞';

  @override
  String get tavernLorePosAnBottom => '작가 노트 뒤';

  @override
  String get tavernLorePosExampleTop => '예시 앞';

  @override
  String get tavernLorePosExampleBottom => '예시 뒤';

  @override
  String get tavernLorePosOutlet => '아울렛';

  @override
  String get tavernLoreLogic => '보조 키워드 조건';

  @override
  String get tavernLoreLogicAndAny => '하나라도 포함';

  @override
  String get tavernLoreLogicAndAll => '모두 포함';

  @override
  String get tavernLoreLogicNotAny => '모두 미포함';

  @override
  String get tavernLoreLogicNotAll => '일부 미포함';

  @override
  String get tavernLoreProbability => '발동 확률';

  @override
  String get tavernLoreCase => '대소문자 구분';

  @override
  String get tavernLoreWhole => '전체 단어 일치';

  @override
  String get tavernLoreDefault => '기본값';

  @override
  String get tavernLoreYes => '예';

  @override
  String get tavernLoreNo => '아니요';

  @override
  String get tavernLorePosDepth => '깊이 지정';

  @override
  String get tavernLibraryBookOpen => '항목 보기 및 편집';

  @override
  String get tavernLibraryBookNote => '변경 사항이 이 로어북에 바로 저장되며, 연결된 모든 곳에서 다음 턴부터 새 내용을 써요.';

  @override
  String get tavernBranchDelete => '이 분기 삭제';

  @override
  String get tavernBranchDeleteTitle => '이 분기를 삭제할까요?';

  @override
  String tavernBranchDeleteMessage(int count) {
    return '이 분기와 하위 분기의 메시지 총 $count개를 삭제해요. 몇 초 동안 실행 취소할 수 있으며 현재 진행 중인 줄기에는 영향이 없어요.';
  }

  @override
  String tavernLetterFrom(String from) {
    return '$from의 편지';
  }

  @override
  String get tavernLetter => '편지 한 통';

  @override
  String get tavernComponentMore => '펼치기';

  @override
  String get tavernComponentLess => '접기';

  @override
  String get tavernItemTaken => '획득';

  @override
  String get tavernClue => '단서';

  @override
  String tavernPhoneFrom(String from) {
    return '$from에게서 온 메시지';
  }

  @override
  String get tavernPhoneMessage => '메시지 한 통';

  @override
  String tavernRollCheck(String skill) {
    return '판정: $skill';
  }

  @override
  String get tavernRoll => '주사위 굴리기';

  @override
  String get tavernRollSuccess => '성공';

  @override
  String get tavernRollFailure => '실패';

  @override
  String get tavernGameHere => '여기에 미니게임이 있지만 아직 이곳에서는 플레이할 수 없어요';

  @override
  String tavernCanvasReplied(String name) {
    return '$name의 답변이 도착했어요';
  }

  @override
  String get tavernMvuIssues => '이 카드의 변수 업데이트에 문제가 발생했어요';

  @override
  String get tavernMvuUnfinished => '이 메시지의 변수가 끝까지 업데이트되지 않았어요. 본문은 유지되었어요';

  @override
  String get tavernRegexEdit => '규칙 편집';

  @override
  String get tavernRegexFieldName => '이름';

  @override
  String get tavernRegexFieldFindHelp => '/패턴/플래그 형식으로 입력 (예: /(안녕|잘자)/gi)';

  @override
  String get tavernRegexFieldReplaceHelp => '\$1은 첫 번째 그룹, {{match}}는 일치한 전체 문자열이에요';

  @override
  String get tavernRegexFieldTrim => '먼저 제거할 문자열';

  @override
  String get tavernRegexFieldTrimHelp => '한 줄에 하나씩 입력하면 치환하기 전에 일치한 부분에서 먼저 지워요';

  @override
  String get tavernRegexPlacement => '적용 대상';

  @override
  String get tavernRegexPlaceUser => '내 메시지';

  @override
  String get tavernRegexPlaceAi => '답변';

  @override
  String get tavernRegexPlaceSlash => '슬래시 명령어';

  @override
  String get tavernRegexPlaceWorld => '로어북';

  @override
  String get tavernRegexPlaceReasoning => '추론';

  @override
  String get tavernRegexPhase => '적용 범위';

  @override
  String get tavernRegexPhaseWrite => '원본';

  @override
  String get tavernRegexPhaseDisplay => '표시만 변경';

  @override
  String get tavernRegexPhasePrompt => '전송만 변경';

  @override
  String get tavernRegexPhaseBoth => '표시 및 전송';

  @override
  String get tavernRegexPhaseNote => '원본: 저장된 메시지를 직접 수정해요. 표시만 변경: 저장 내용은 그대로 두고 화면만 바꿔요. 전송만 변경: 모델에 보내는 내용만 바꿔요.';

  @override
  String get tavernRegexMinDepth => '최소 깊이';

  @override
  String get tavernRegexMaxDepth => '최대 깊이';

  @override
  String get tavernRegexDepthHelp => '비워 두면 제한 없음, 0은 가장 최신 메시지예요';

  @override
  String get tavernRegexSubstitute => '패턴 내 매크로';

  @override
  String get tavernRegexSubstituteNone => '치환 안 함';

  @override
  String get tavernRegexSubstituteRaw => '그대로 치환';

  @override
  String get tavernRegexSubstituteEscaped => '이스케이프 후 치환';

  @override
  String get tavernRegexRunOnEdit => '메시지 편집 시에도 실행';

  @override
  String get tavernRegexFieldEnabled => '이 규칙 사용';

  @override
  String get tavernRegexSavedIncompatible => '저장했어요. 이 규칙은 여기서 실행할 수 없어 사용할 때 건너뛰어요';

  @override
  String get tavernRegexGone => '이 규칙은 이미 삭제되었어요. 목록으로 돌아가 새로고침해 주세요';

  @override
  String get tavernRegexDeferred => '매크로를 포함하고 있어 실제로 실행해 봐야 동작 여부를 알 수 있어요';

  @override
  String get tavernRegexTryDraft => '현재 입력값으로 테스트';

  @override
  String get tavernRegexDepthAny => '제한 없음';

  @override
  String get tavernCanvas => '전체 페이지 캔버스 (시험판)';

  @override
  String tavernCardScriptsHint(int count) {
    return '카드 스크립트 $count개를 실행하려면 전체 페이지 캔버스가 필요해요';
  }

  @override
  String get tavernCardScriptsHintAction => '켜기';

  @override
  String get tavernRender => '표시 방식';

  @override
  String get tavernRenderSubtitle => '이 캐릭터의 1:1 대화에만 적용돼요. 상태창이나 꾸미기는 웹페이지 또는 캔버스가 필요하며, 카드 스크립트는 캔버스에서만 실행돼요';

  @override
  String get tavernRenderText => '텍스트';

  @override
  String get tavernRenderIslands => '메시지 웹';

  @override
  String get tavernRenderCanvas => '전체 캔버스';

  @override
  String get tavernCanvasSubtitle =>
      '대화 전체를 하나의 ST 구조 웹페이지로 렌더링해 스타일이 메시지를 넘어 적용되고 카드 스크립트도 실행돼요(스크립트를 막으려면 위 차단 옵션을 켜세요). 비주얼 노벨 모드에서는 쓰지 않아요.';

  @override
  String get tavernCanvasReloaded => '화면을 새로고침했어요';

  @override
  String get tavernLowPower => '절전 렌더링';

  @override
  String get tavernLowPowerSubtitle => '카드 웹페이지의 블러 효과와 반복 애니메이션을 꺼서 기기가 더 부드럽게 동작해요';

  @override
  String tavernGroupSpeaking(String name) {
    return '$name 발언 중';
  }

  @override
  String tavernGroupThen(String names) {
    return '다음 순서: $names';
  }

  @override
  String get tavernGroupNoSpeakers => '이번 턴에는 아무도 말하지 않았어요. 위에서 이름을 탭해 발언할 캐릭터를 골라 주세요.';

  @override
  String get tavernGroupSpeakNext => '모두 이어서 말하게 하기';

  @override
  String get tavernGroupNew => '새 그룹 채팅';

  @override
  String get tavernGroupMembers => '참여 캐릭터';

  @override
  String get tavernGroupMembersNote => '선택한 순서대로 배치되며, 첫 번째 캐릭터가 호스트가 돼요';

  @override
  String get tavernGroupHost => '호스트';

  @override
  String get tavernGroupTitle => '그룹 이름';

  @override
  String get tavernGroupActivation => '발언 순서 방식';

  @override
  String get tavernGroupNatural => '자연스럽게';

  @override
  String get tavernGroupListOrder => '목록 순서대로';

  @override
  String get tavernGroupRandom => '랜덤';

  @override
  String get tavernGroupManual => '수동';

  @override
  String get tavernGroupDirector => '디렉터';

  @override
  String get tavernGroupNaturalNote => 'SillyTavern처럼 이름이 불린 캐릭터가 먼저 말하고, 나머지는 각자의 말수 설정에 따라 말해요';

  @override
  String get tavernGroupListOrderNote => '매 턴 목록 위에서부터 차례대로 말해요(음소거된 캐릭터는 건너뛰어요).';

  @override
  String get tavernGroupRandomNote => '매 턴 아직 발언하지 않은 캐릭터 중 한 명을 무작위로 골라요.';

  @override
  String get tavernGroupManualNote => '아무도 스스로 말하지 않아요. 입력창 위의 이름을 탭한 캐릭터만 말해요.';

  @override
  String get tavernGroupDirectorNote => '디렉터가 스토리 흐름에 맞춰 다음 발언자를 지목해요.';

  @override
  String get tavernGroupPickTwo => '최소 2명의 캐릭터를 선택해 주세요';

  @override
  String tavernGroupCreate(int count) {
    return '그룹 만들기 ($count명)';
  }

  @override
  String tavernGroupCreateFailed(String reason) {
    return '그룹을 만들지 못했어요: $reason';
  }

  @override
  String get tavernGroupTag => '그룹';

  @override
  String tavernGroupMemberCount(int count) {
    return '$count명';
  }

  @override
  String get tavernGroupSettings => '그룹 채팅 설정';

  @override
  String get tavernGroupMaxSpeakers => '턴당 최대 발언 수';

  @override
  String get tavernGroupSelfResponses => '연속 발언 허용';

  @override
  String get tavernGroupSelfResponsesNote => '방금 말한 캐릭터가 이번 턴에 다시 말할 수 있어요';

  @override
  String tavernGroupHostNote(String name) {
    return '\'$name\' 캐릭터가 호스트예요. 이야기의 공유 상태는 이 카드에 저장돼요';
  }

  @override
  String get tavernGroupMuted => '음소거';

  @override
  String get tavernGroupMutedNote => '스스로 말하지 않지만, 직접 지목하면 평소처럼 말해요.';

  @override
  String get tavernGroupTalkativeness => '말수';

  @override
  String get tavernGroupTalkativenessNote => '\'자연스럽게\' 모드에서 값이 높을수록 발언할 확률이 높아져요.';

  @override
  String get tavernGroupHelperModel => '보조 모델 사용';

  @override
  String get tavernGroupHelperModelNote => '조연 캐릭터에 적합해요. 자동 모드에서는 DeepSeek의 경우 Flash(추론 끔)를 쓰고, 다른 채널에서는 메인 모델을 써요.';

  @override
  String get tavernGroupMoveUp => '앞으로 이동';

  @override
  String get tavernGroupMoveDown => '뒤로 이동';

  @override
  String get tavernGroupRemove => '그룹에서 제거';

  @override
  String get tavernGroupAdd => '캐릭터 추가';

  @override
  String get tavernGroupNoOthers => '책장의 모든 캐릭터가 이미 그룹에 있어요';

  @override
  String get tavernGroupUnavailable => '캐릭터 카드 없음';

  @override
  String tavernGroupSaveFailed(String reason) {
    return '저장하지 못했어요: $reason';
  }

  @override
  String get tavernGroupErrorNotGroup => '더 이상 그룹 채팅이 아니에요';

  @override
  String get tavernGroupErrorCharacterNotFound => '이 캐릭터의 카드를 찾을 수 없어요';

  @override
  String get tavernGroupErrorMemberExists => '이미 그룹에 있는 캐릭터예요';

  @override
  String get tavernGroupErrorMemberNotFound => '이미 그룹에 없는 캐릭터예요';

  @override
  String get tavernGroupErrorInvalidMembers => '중복 없이 최소 1명의 캐릭터가 필요해요';

  @override
  String get tavernGroupErrorInvalidTalkativeness => '말수 값은 0에서 1 사이여야 해요';

  @override
  String get tavernGroupErrorInvalidLimit => '매 턴 최소 1명은 발언해야 해요';

  @override
  String get tavernGroupErrorInvalidOrder => '정렬 순서가 현재 그룹 멤버와 맞지 않아요. 다시 열어서 정렬해 주세요';

  @override
  String get tavernGroupErrorHostInUse => '이 캐릭터는 그룹 채팅의 호스트예요. 먼저 해당 그룹 채팅을 삭제해 주세요';

  @override
  String get tavernGroupErrorInvalidTitle => '그룹 이름은 공백만 입력할 수 없어요';

  @override
  String tavernToolRollUnsettled(String dice) {
    return '🎲 $dice: 결과가 아직 확인되지 않았어요';
  }

  @override
  String tavernToolRollNotDone(String dice) {
    return '🎲 $dice: 굴리지 않았어요';
  }

  @override
  String tavernToolRollPass(int target) {
    return '목표 $target, 성공';
  }

  @override
  String tavernToolRollFail(int target) {
    return '목표 $target, 실패';
  }

  @override
  String tavernToolMemory(String text) {
    return '기억하려는 내용: \'$text\'';
  }

  @override
  String get tavernToolMemoryAccept => '기억하기';

  @override
  String get tavernToolMemoryReject => '안 함';

  @override
  String get tavernToolMemoryStaged => '이번 턴이 끝난 뒤 결정할 수 있어요';

  @override
  String tavernToolMemoryIneligible(String reason) {
    return '지금은 확정할 수 없어요: $reason';
  }

  @override
  String get tavernToolMemoryAccepted => '기억했어요';

  @override
  String get tavernToolMemoryAuto => '자동 설정에 따라 기억했어요';

  @override
  String get tavernToolMemoryRejected => '기억하지 않았어요';

  @override
  String get tavernToolMemoryInactive => '이번 턴이 정상적으로 끝나지 않아 기억하지 않았어요';

  @override
  String get tavernToolMemoryWaiting => '이전 결정이 아직 확정되지 않았어요';

  @override
  String tavernToolMemoryNotApplied(String reason) {
    return '기억하지 못했어요: $reason';
  }

  @override
  String tavernToolMemoryFailed(String detail) {
    return '확정하지 못했어요: $detail';
  }

  @override
  String get tavernToolReasonRevision => '내용이 변경되었어요. 새로고침한 뒤 다시 결정해 주세요';

  @override
  String get tavernToolReasonResolved => '이미 결정되었어요';

  @override
  String get tavernToolReasonContext => '대화가 변경되었어요';

  @override
  String get tavernToolReasonDeleted => '해당 답변이 삭제되었어요';

  @override
  String get tavernToolReasonChanged => '해당 답변이 수정되었어요';

  @override
  String get tavernToolReasonBranch => '현재 분기에 있지 않아요';

  @override
  String get tavernToolReasonInactive => '더 이상 유효하지 않아요';

  @override
  String get tavernToolReasonUnknown => '원인 불명';

  @override
  String get tavernToolPolicy => '도구';

  @override
  String get tavernToolPolicyRoll => '캐릭터 주사위 굴리기 허용';

  @override
  String get tavernToolPolicyRollSubtitle => '답변 중 주사위가 필요할 때 태번이 직접 굴리고 결과를 기록해요';

  @override
  String get tavernToolPolicyRemember => '캐릭터 기억하기 허용';

  @override
  String get tavernToolPolicyRememberSubtitle => '캐릭터가 기억할 가치가 있다고 판단한 내용을 아래 방식대로 메모리에 저장해요';

  @override
  String get tavernToolPolicyMode => '기억 방식';

  @override
  String get tavernToolPolicyModeAsk => '먼저 물어보기';

  @override
  String get tavernToolPolicyModeAuto => '자동';

  @override
  String get tavernToolPolicyDiagnostics => '설정의 일부를 읽을 수 없어 해당 도구를 우선 꺼 두었어요';

  @override
  String get tavernToolPolicyNote => 'DeepSeek에서 추론이 꺼져 있을 때만 작동하며 다음 턴부터 적용돼요. 캐릭터 카드에서 개별적으로 끌 수도 있어요.';

  @override
  String tavernToolPolicyFailed(String detail) {
    return '변경하지 못했어요: $detail';
  }

  @override
  String get tavernChatTools => '현재 대화의 도구';

  @override
  String get tavernChatToolFollow => '설정 따름';

  @override
  String get tavernChatToolOn => '켜짐';

  @override
  String get tavernChatToolOff => '꺼짐';

  @override
  String tavernChatToolNow(String roll, String remember) {
    return '현재 대화 적용: 주사위 $roll, 기억하기 $remember';
  }

  @override
  String get tavernChatToolHeld => '태번 설정에서 꺼져 있으면 여기서 켜도 작동하지 않아요';

  @override
  String tavernInspectRequests(int count) {
    return '요청 $count회';
  }

  @override
  String tavernInspectUsageTotals(String prompt, String hit, String completion) {
    return '입력 $prompt (캐시 $hit) · 출력 $completion';
  }

  @override
  String get tavernReqUsagePrompt => '입력';

  @override
  String get tavernReqUsageCache => '캐시';

  @override
  String get tavernReqUsageCompletion => '출력';

  @override
  String tavernReqUsageLine(String field, String parts) {
    return '$field: $parts';
  }

  @override
  String get tavernReqUsageJoin => ', ';

  @override
  String tavernReqUsageKnown(String known) {
    return '확인됨 $known';
  }

  @override
  String tavernReqUsageUnknown(int count) {
    return '요청 $count건 알 수 없음';
  }

  @override
  String tavernReqUsageMissing(int count) {
    return '요청 $count건 미보고';
  }

  @override
  String tavernReqUsageInvalid(int count) {
    return '요청 $count건 수치 오류';
  }

  @override
  String get tavernToolFailBudget => '이번 턴의 도구 호출 횟수를 모두 써서 여기서 멈췄어요. 이미 굴린 주사위는 그대로 반영돼요.';

  @override
  String get tavernToolFailBatch => '모델이 한 번에 너무 많은 도구를 요청해 이번 묶음은 실행하지 않았어요';

  @override
  String get tavernToolFailProtocol => '모델의 도구 호출 형식이 올바르지 않아 실행하지 않았어요';

  @override
  String get tavernToolFailSnapshot => '이 모델의 답변으로는 도구를 이어서 쓸 수 없어 여기서 멈췄어요';

  @override
  String get tavernToolFailReceipt => '도구 결과를 저장하지 못했어요. 잠시 후 이번 턴을 다시 확인해 주세요';

  @override
  String get tavernToolFailAnchor => '이번 턴 도중에 대화가 바뀌어 이어서 작성하지 않았어요';

  @override
  String get tavernToolFail => '도구를 사용하는 중 오류가 발생했어요';

  @override
  String tavernToolFailDetail(String detail) {
    return '도구를 사용하는 중 오류가 발생했어요: $detail';
  }

  @override
  String get tavernDiceUnsettled => '결과가 아직 확인되지 않았어요. 다시 확인해 보세요';

  @override
  String get tavernDicePending => '지난 주사위 결과가 아직 확인되지 않았어요';

  @override
  String get tavernDiceRecheck => '다시 확인';

  @override
  String get tavernDiceForget => '이번 굴림 포기';

  @override
  String get tavernDiceBusy => '지금 바빠요. 이번 턴 작성이 끝난 뒤 굴려 주세요';

  @override
  String get tavernDiceOff => '태번 설정에서 주사위 기능이 꺼져 있어요';

  @override
  String tavernDiceFailed(String detail) {
    return '주사위를 굴리지 못했어요: $detail';
  }

  @override
  String tavernDiceNotSaved(String detail) {
    return '확정하지 못했어요: $detail';
  }

  @override
  String get tavernChannel => '채널';

  @override
  String get tavernChannelDeepSeek => 'DeepSeek 공식';

  @override
  String get tavernChannelDeepSeekNote => '앱에 입력한 DeepSeek 키를 사용해요';

  @override
  String get tavernChannelAdd => '채널 추가';

  @override
  String get tavernChannelEdit => '채널 편집';

  @override
  String get tavernChannelsNote =>
      '모든 OpenAI 호환 서비스(중계 서버, OpenRouter, 로컬 모델 등)를 지원해요. 키는 이 기기의 보안 저장소에만 보관되며, 비용 추정은 DeepSeek 공식 요금만 지원하고 다른 채널은 토큰만 기록해요.';

  @override
  String get tavernChannelName => '이름';

  @override
  String get tavernChannelNameHint => '비워 두면 주소를 사용해요';

  @override
  String get tavernChannelBaseUrlInvalid => 'http:// 또는 https://로 시작해야 해요';

  @override
  String get tavernChannelKeyOptional => '키가 필요 없는 로컬 서버는 비워 두어도 돼요';

  @override
  String get tavernChannelKeyKept => '키가 저장되어 있어요. 비워 두면 그대로 유지돼요';

  @override
  String get tavernChannelFetchModels => '목록 가져오기';

  @override
  String get tavernChannelFetching => '가져오는 중…';

  @override
  String tavernChannelFetchFailed(String detail) {
    return '모델 목록을 가져오지 못했어요 ($detail). 모델 이름을 직접 입력할 수 있어요';
  }

  @override
  String get tavernChannelNoModels => '이 서비스는 모델 목록을 제공하지 않아요. 모델 이름을 직접 입력해 주세요';

  @override
  String get tavernChannelModelHint => '제공업체에서 안내한 모델 이름';

  @override
  String get tavernChannelModelMissing => '모델 이름을 입력해 주세요';

  @override
  String get tavernChannelPickModel => '모델 선택';

  @override
  String get tavernChannelSearchModels => '모델 검색';

  @override
  String get tavernChannelDeepSeekApi => 'DeepSeek API 형식으로 전송';

  @override
  String get tavernChannelDeepSeekApiNote => 'DeepSeek 이어 쓰기와 추론 스위치를 활성화해요. 공식 API나 그대로 전달하는 중계 서버에서만 켜세요.';

  @override
  String get tavernChannelDelete => '채널 삭제';

  @override
  String tavernChannelDeleteTitle(String name) {
    return '\'$name\'을(를) 삭제할까요?';
  }

  @override
  String get tavernChannelDeleteMessage => '저장된 키도 함께 삭제돼요. 현재 사용 중이라면 DeepSeek 공식으로 돌아가요.';

  @override
  String get tavernChannelCopyFromApp => '앱 채널에서 복사';

  @override
  String get tavernSetupDeepSeek => 'DeepSeek API 키 입력';

  @override
  String get tavernSetupChannelNote => '서드파티, 중계 서버 또는 내 컴퓨터의 로컬 모델';

  @override
  String tavernChannelFromApp(String name) {
    return '태번에서 앱의 \'$name\' 채널을 사용하도록 변경했어요';
  }

  @override
  String get tavernModelName => '모델 이름';

  @override
  String get tavernNumberCustom => '직접 입력';

  @override
  String get tavernNumberType => '숫자 입력';

  @override
  String tavernNumberRange(String min, String max) {
    return '$min에서 $max 사이의 숫자를 입력해 주세요';
  }

  @override
  String tavernNumberRangeWhole(String min, String max) {
    return '$min에서 $max 사이의 정수를 입력해 주세요';
  }

  @override
  String get tavernTopP => 'Top P';

  @override
  String get tavernPresencePenalty => '존재 페널티';

  @override
  String get tavernFrequencyPenalty => '빈도 페널티';

  @override
  String get tavernPresetSampling => '샘플링';

  @override
  String get tavernChannelHeaders => '요청 헤더 (선택)';

  @override
  String get tavernChannelHeadersNote => '한 줄에 하나씩 \'이름: 값\' 형식으로 입력하세요. 키와 마찬가지로 이 기기의 보안 저장소에 보관돼요.';

  @override
  String get tavernChannelHeadersInvalid => '각 줄을 \'이름: 값\' 형식으로 입력해 주세요';

  @override
  String get tavernAuxiliary => '보조 모델';

  @override
  String get tavernAuxiliaryNote => '디렉터, 그룹 채팅 발언자 선택, 비밀 등 백그라운드 요청에 사용해요';

  @override
  String get tavernAuxiliaryAuto => '자동';

  @override
  String get tavernAuxiliaryAutoNote => '메인 채널을 따라가요. DeepSeek에서는 Flash를, 다른 채널에서는 같은 모델을 써요';

  @override
  String get tavernAuxiliaryDeepSeek => 'DeepSeek Flash';

  @override
  String get tavernChannelKeyClear => '지우기';

  @override
  String get tavernChannelKeyCleared => '저장할 때 키가 삭제돼요';

  @override
  String get tavernDrafts => '초안';

  @override
  String get tavernDraftsSubtitle => '변경 사항을 먼저 초안에 담아 두고, 원하는 항목만 실제 카드에 적용해요';

  @override
  String get tavernDraftsForCard => 'AI로 이 카드 수정';

  @override
  String get tavernDraftsEmpty => '아직 초안이 없어요';

  @override
  String get tavernDraftsEmptyOwn => '새 초안을 만들어 AI에게 이 카드를 어떻게 바꾸고 싶은지 알려 주세요.';

  @override
  String get tavernDraftsEmptyAll => '캐릭터 페이지에서 초안을 열거나 파일에서 초안을 시작하세요. 파일은 바로 가져오지 않고 초안으로만 열려요.';

  @override
  String get tavernDraftNew => '새 초안';

  @override
  String get tavernDraftFromFile => '파일에서 초안 만들기';

  @override
  String tavernDraftSeedUnsupported(String name) {
    return '$name 파일은 캐릭터 카드나 로어북이 아니라 초안을 만들 수 없어요';
  }

  @override
  String get tavernDraft => '초안';

  @override
  String get tavernDraftSubtitle => '초안의 변경 사항은 아직 실제 카드에 적용되지 않았어요';

  @override
  String get tavernDraftGone => '이 초안은 이미 삭제되었어요';

  @override
  String get tavernDraftKindCharacter => '캐릭터 카드';

  @override
  String get tavernDraftKindPreset => '프리셋';

  @override
  String tavernDraftNewSource(String name) {
    return '$name (미저장)';
  }

  @override
  String get tavernDraftGreetings => '추가 첫 인사';

  @override
  String tavernDraftEntry(int n) {
    return '$n번 항목';
  }

  @override
  String get tavernDraftNoChanges => '아직 변경 사항이 없어요';

  @override
  String get tavernDraftNoChangesHint => '아래에 AI에게 원하는 수정 내용을 적어 주세요';

  @override
  String get tavernDraftBefore => '이전';

  @override
  String get tavernDraftAfter => '변경 후';

  @override
  String get tavernDraftAbsent => '(없음)';

  @override
  String get tavernDraftRemoved => '삭제됨';

  @override
  String get tavernDraftAppliedChange => '적용됨';

  @override
  String tavernDraftDependsOn(int n) {
    return '앞선 변경 사항 $n건과 함께 적용해야 해요';
  }

  @override
  String get tavernDraftRemoveChange => '초안에서 이 항목 제외';

  @override
  String tavernDraftApply(int n) {
    return '$n건 적용';
  }

  @override
  String get tavernDraftSaveNew => '새 항목으로 저장';

  @override
  String get tavernDraftSavedNew => '새 항목으로 저장했어요';

  @override
  String get tavernDraftChecked => '검사 완료, 발견된 문제가 없어요';

  @override
  String get tavernDraftCannotApply => '정규식과 프리셋 초안은 아직 미리보기만 가능하며 적용할 수 없어요';

  @override
  String tavernDraftApplied(String name) {
    return '\'$name\'에 적용했어요';
  }

  @override
  String get tavernDraftNoChange => '현재와 같아서 변경할 내용이 없어요';

  @override
  String tavernDraftNotApplied(String reason) {
    return '적용하지 못했어요: $reason';
  }

  @override
  String get tavernDraftUnconfirmed => '쓰기 결과가 아직 확인되지 않았어요. 중복해서 누르지 말고 잠시 후 버전 기록에서 확인해 주세요.';

  @override
  String tavernDraftApplyUnknown(String reason) {
    return '결과를 받지 못했어요 ($reason). 다시 누르면 같은 작업을 이어서 진행해요';
  }

  @override
  String tavernDraftBehind(String name) {
    return '초안을 만든 뒤 \'$name\'이(가) 수정되었어요. 최신 버전을 기준으로 이어서 변경 사항을 다시 확인해 주세요.';
  }

  @override
  String get tavernDraftCatchUp => '현재 버전 기준으로 이어하기';

  @override
  String get tavernDraftChangedMeanwhile => '초안이 방금 수정되어 새로고침했어요';

  @override
  String get tavernDraftPending => '이전 쓰기 작업이 아직 확인되지 않아 지금은 다시 적용할 수 없어요';

  @override
  String get tavernDraftDelete => '초안 삭제';

  @override
  String get tavernDraftDeleteTitle => '이 초안을 삭제할까요?';

  @override
  String get tavernDraftDeleteBody => '초안만 삭제되며, 이미 카드에 적용된 내용은 그대로 남아요.';

  @override
  String get tavernDraftAskHint => '어떻게 바꿀까요? 예: 첫 인사를 좀 더 차갑게 바꿔 줘';

  @override
  String get tavernDraftAiSend => 'AI에게 수정 요청';

  @override
  String get tavernDraftAiStop => '중지';

  @override
  String get tavernDraftAiTitle => 'AI';

  @override
  String get tavernDraftAiRunning => '수정하는 중…';

  @override
  String get tavernDraftAiDone => '수정이 끝났어요. 위에서 변경 사항을 고른 뒤 적용하세요';

  @override
  String get tavernDraftAiStopped => '중지했어요';

  @override
  String get tavernDraftAiConflict => '그사이 초안이 수정되어 AI가 작업을 멈췄어요';

  @override
  String get tavernDraftAiBudget => '요청 4회를 모두 사용해 여기서 멈췄어요';

  @override
  String get tavernDraftAiFailed => '오류가 발생했어요';

  @override
  String get tavernDraftAiInterrupted => '중단됨 (앱이 종료되었음)';

  @override
  String get tavernDraftEarlier => '이전 요청 기록';

  @override
  String tavernDraftRunReceipts(int changes, int requests) {
    return '수정 $changes건 · 요청 $requests회';
  }

  @override
  String get tavernDraftHistory => '버전 기록';

  @override
  String get tavernDraftHistoryEmpty => '아직 기록된 버전이 없어요';

  @override
  String get tavernDraftHistoryNote => '되돌리면 새 버전으로 저장되며, 이후 버전과 이미지, 대화에는 영향이 없어요.';

  @override
  String tavernDraftVersion(int n) {
    return '버전 $n';
  }

  @override
  String get tavernDraftVersionCurrent => '현재';

  @override
  String get tavernDraftRestore => '이 버전으로 되돌리기';

  @override
  String tavernDraftRestoreTitle(int n) {
    return '버전 $n 시점으로 되돌릴까요?';
  }

  @override
  String get tavernDraftRestoreBody => '새 버전으로 저장돼요.';

  @override
  String tavernDraftRestored(int n) {
    return '버전 $n 시점으로 되돌렸어요';
  }

  @override
  String get tavernDraftRestoreMoved => '그사이 다시 수정되었어요. 새로고침한 뒤 다시 시도해 주세요';

  @override
  String get tavernDraftPrompt => '초안으로 프롬프트 미리보기';

  @override
  String get tavernDraftPromptSubtitle => '선택한 변경 사항을 반영했을 때 다음 턴에 전송될 내용을 확인해요. 실제로 전송되지는 않아요';

  @override
  String get tavernDraftPromptFrom => '이어할 대화 선택';

  @override
  String get tavernDraftPromptFirst => '새 대화의 첫 문장';

  @override
  String get tavernDraftPromptText => '다음 문장 (선택)';

  @override
  String get tavernDraftPromptTextHint => '내가 할 말';

  @override
  String get tavernDraftPromptShow => '프롬프트 보기';

  @override
  String get tavernDraftPromptComplete => '프롬프트';

  @override
  String get tavernDraftPromptUnsupported => '이 카드의 일부 내용은 미리보기에서 그대로 조합할 수 없어요';

  @override
  String get tavernDraftPromptNote => '카드의 스크립트는 미리보기에서 실행되지 않아요.';

  @override
  String tavernDraftUsagePartial(String prompt, String completion) {
    return '보고됨: 입력 $prompt · 출력 $completion (일부 요청은 사용량을 보고하지 않았어요)';
  }

  @override
  String get tavernDraftTrial => '시범 대화';

  @override
  String get tavernDraftTrialSubtitle => '초안을 적용해 임시 대화에서 몇 마디 나눠 봐요. 실제 대화에는 영향이 없어요';

  @override
  String get tavernDraftTrialNote => '실제로 모델을 호출하며 사용량만큼 과금돼요. 최대 4문장까지 가능해요.';

  @override
  String tavernDraftTrialLine(int n) {
    return '$n번째 문장';
  }

  @override
  String get tavernDraftTrialMore => '문장 추가';

  @override
  String get tavernDraftTrialPlay => '시범 대화 시작';

  @override
  String get tavernDraftTrialRunning => '진행 중…';

  @override
  String get tavernDraftTrialDone => '완료';

  @override
  String get tavernDraftTrialUnsupported => '이 초안은 아직 시범 대화를 지원하지 않아요';

  @override
  String get tavernImportFromDeepSeek => 'DeepSeek에서 대화 가져오기';

  @override
  String get tavernImportFromDeepSeekSubtitle => 'DeepSeek 설정에서 내보낸 ZIP 파일 선택';

  @override
  String get tavernDeepSeekTitle => 'DeepSeek 대화 가져오기';

  @override
  String tavernDeepSeekFound(int count) {
    return '대화 $count개를 찾았어요. 가져올 대화를 선택해 주세요';
  }

  @override
  String tavernDeepSeekMessages(int count) {
    return '메시지 $count개';
  }

  @override
  String get tavernDeepSeekUntitled => '제목 없는 대화';

  @override
  String get tavernDeepSeekAlready => '이미 가져온 대화예요. 탭해서 이어서 보기';

  @override
  String tavernDeepSeekMore(int count) {
    return '더 보기 ($count개 남음)';
  }

  @override
  String tavernDeepSeekTake(int count) {
    return '가져오기 ($count)';
  }

  @override
  String get tavernDeepSeekTaking => '가져오는 중…';

  @override
  String get tavernDeepSeekNotExport => 'DeepSeek에서 내보낸 대화 파일이 아니에요';

  @override
  String get tavernDeepSeekNotExportMessage => 'DeepSeek에서 전체 대화 기록을 내보내 받은 ZIP 파일을 선택해 주세요';

  @override
  String get tavernDeepSeekFailed => '가져오지 못했어요. 다시 시도해 주세요';

  @override
  String tavernDeepSeekTaken(int count) {
    return '대화 $count개를 가져왔어요. 나머지는 대화 목록에서 볼 수 있어요';
  }

  @override
  String get tavernIslandStoryWaiting => '이 메시지의 데이터를 불러오는 중…';

  @override
  String tavernIslandStoryFailed(String reason) {
    return '이 메시지의 데이터를 읽지 못했어요: $reason';
  }

  @override
  String get tavernPacks => '플레이 팩';

  @override
  String get tavernPacksSubtitle => '설치한 뒤 전역, 캐릭터 또는 대화에 추가해야 적용돼요';

  @override
  String get tavernPacksEmpty => '아직 플레이 팩이 없어요';

  @override
  String get tavernPacksEmptyNote => '.dshpack 플레이 팩을 가져올 수 있어요. 가져오면 저장만 되며 자동으로 활성화되거나 캐릭터가 만들어지지 않아요.';

  @override
  String get tavernPackImport => '플레이 팩 가져오기';

  @override
  String tavernPackInstalled(String title, String version) {
    return '\'$title\' $version 가져오기를 완료했어요';
  }

  @override
  String tavernPackAlreadyInstalled(String title, String version) {
    return '\'$title\' $version 버전은 이미 같은 내용으로 설치되어 있어요';
  }

  @override
  String tavernPackVersionCount(int n) {
    return '$n개 버전';
  }

  @override
  String tavernPackWithdrawnShort(String version) {
    return '$version (철회됨)';
  }

  @override
  String get tavernPackWithdrawnLabel => '철회됨';

  @override
  String get tavernPackShowWithdrawn => '철회된 버전 표시';

  @override
  String get tavernPackScopeGlobal => '전역 사용';

  @override
  String get tavernPackScopeCharacter => '이 캐릭터의 플레이 팩';

  @override
  String get tavernPackScopeChat => '이 대화의 플레이 팩';

  @override
  String get tavernPackForCardSubtitle => '이 카드의 모든 대화에 적용돼요';

  @override
  String get tavernPackBindingsSubtitle => '수정한 뒤 저장해야 적용돼요. 미리보기로 조합 결과를 먼저 확인할 수 있어요';

  @override
  String get tavernPackOrderNote =>
      '위에서 아래 순서로 조합되며, 충돌하는 필드의 적용 결과는 미리보기를 기준으로 해요. 항목을 탭하면 버전 변경, 순서 조정, 캐릭터 연결을 할 수 있어요.';

  @override
  String get tavernPackAdd => '플레이 팩 추가';

  @override
  String get tavernPackUnsaved => '저장되지 않음';

  @override
  String get tavernPackResetPending => '저장 시 일회성 상태 초기화';

  @override
  String tavernPackCastMappedCount(int n) {
    return '캐릭터 $n명 연결됨';
  }

  @override
  String get tavernPackRemovedBindings => '제거됨';

  @override
  String get tavernPackPickVersion => '버전 변경';

  @override
  String get tavernPackMoveUp => '위로 이동';

  @override
  String get tavernPackMoveDown => '아래로 이동';

  @override
  String get tavernPackResetOnce => '일회성 상태 초기화';

  @override
  String get tavernPackRestore => '복원';

  @override
  String get tavernPackRemoveBinding => '제거';

  @override
  String get tavernPackSaved => '저장했어요';

  @override
  String tavernPackUnanswered(String reason) {
    return '결과를 받지 못했어요: $reason. 저장을 다시 누르면 같은 작업을 재시도해요';
  }

  @override
  String get tavernPackVersion => '버전';

  @override
  String get tavernPackAddGlobal => '전역에 추가';

  @override
  String get tavernPackAddNote => '특정 캐릭터나 대화에만 적용하려면 캐릭터 페이지나 무대 패널에서 추가하세요';

  @override
  String get tavernPackCast => '캐릭터';

  @override
  String get tavernPackCastNote => '가져오면 새 캐릭터가 만들어지며, 원래 카드는 바뀌지 않아요.';

  @override
  String get tavernPackCastFromCard => '전체 캐릭터 카드';

  @override
  String get tavernPackCastImportAction => '캐릭터로 가져오기';

  @override
  String tavernPackCastImportTitle(String name) {
    return '\'$name\'을(를) 새 캐릭터로 가져올까요?';
  }

  @override
  String get tavernPackCastImportNote => '캐릭터 라이브러리에 새 캐릭터를 만들어요. 나중에 플레이 팩 버전을 바꿔도 덮어쓰지 않아요.';

  @override
  String tavernPackCastImported(String name) {
    return '\'$name\'을(를) 가져왔어요';
  }

  @override
  String get tavernPackCastNotAdopted => '이번에는 캐릭터를 만들지 못했어요';

  @override
  String tavernPackCastUnknown(String state) {
    return '결과가 아직 확인되지 않았어요 ($state). 잠시 후 캐릭터 라이브러리에서 확인해 보세요';
  }

  @override
  String get tavernPackCastMapping => '연결된 캐릭터';

  @override
  String get tavernPackCastMapped => '연결됨';

  @override
  String get tavernPackResources => '리소스';

  @override
  String tavernPackIssueCount(int n) {
    return '안내 $n건';
  }

  @override
  String get tavernPackDeclaration => '선언 검사';

  @override
  String get tavernPackDeclarationNote =>
      '가져오기 검사 결과예요. 설치해도 모든 블록이 실행되는 건 아니며, \'conditional\'이나 \'opaque\'로 표시된 항목은 실행 환경에 따라 적용돼요.';

  @override
  String get tavernPackNothingNoted => '안내 사항 없음';

  @override
  String get tavernPackExportOriginal => '원본 파일 내보내기';

  @override
  String get tavernPackWithdraw => '이 버전 철회';

  @override
  String tavernPackWithdrawTitle(String version) {
    return '$version 버전을 철회할까요?';
  }

  @override
  String get tavernPackWithdrawNote => '철회하면 이 버전을 새로 선택할 수 없지만, 이미 연결된 항목에는 영향이 없어요. 원본 파일과 기록은 그대로 남아 내보낼 수 있어요.';

  @override
  String get tavernPackPreview => '조합 미리보기';

  @override
  String get tavernPackPreviewSubtitle => '현재 변경 사항으로 조합해 봐요. 저장하거나 실행하지 않아요';

  @override
  String get tavernPackPreviewSources => '출처';

  @override
  String get tavernPackPreviewDefinitions => '정의';

  @override
  String get tavernPackPreviewConflicts => '조합 충돌';

  @override
  String get tavernPackPreviewFields => '필드 출처';

  @override
  String get tavernPackPreviewState => '현재 값';

  @override
  String get tavernPackPreviewNote => '미리보기는 읽기 전용이에요. 연결을 저장하거나 변수를 초기화하지 않으며, 모델 요청도 보내지 않아요.';

  @override
  String get tavernPackStateUnavailable => '현재 대화에는 확인할 상태가 아직 없어요';

  @override
  String get tavernPackStateNotValidated => '이번에는 현재 값을 검증하지 않았어요. 정의와 조합 진단을 확인해 주세요';

  @override
  String get tavernPackStateValid => '현재 값이 조합된 정의와 일치해요';

  @override
  String get tavernPackStateInvalid => '현재 값이 조합된 정의와 맞지 않아요';

  @override
  String get tavernPackStateMissing => '현재 대화에 이 값이 없어요';

  @override
  String get tavernPackCardExport => '내보내기 (플레이 팩 포함)';

  @override
  String get tavernPackCardExportMenuSubtitle => '선택한 플레이 팩의 리소스를 카드에 합쳐요';

  @override
  String get tavernPackCardExportSubtitle => '먼저 미리보기로 차단 항목이 없는지 확인한 뒤 내보내세요';

  @override
  String get tavernPackExportFormat => '형식';

  @override
  String get tavernPackExportCopyMedia => '카드 이미지 포함';

  @override
  String get tavernPackExportFlattenNote => '단일 카드로 합치면 적용 범위, 순서, 예산, 타이밍이 플레이 팩 모드와 약간 달라질 수 있어요.';

  @override
  String get tavernPackExportNoResources => '이 카드에 활성화된 플레이 팩 중 카드에 합칠 수 있는 리소스가 없어요';

  @override
  String get tavernPackExportFindings => '미리보기 결과';

  @override
  String tavernPackExportMappings(int ids, int resources) {
    return '식별자 $ids개, 리소스 $resources개를 다시 썼어요';
  }

  @override
  String get tavernPackExportGo => '내보내기';

  @override
  String get tavernPackExportPreviewFirst => '먼저 미리보기';

  @override
  String get tavernPackExportBlocked => '차단 항목이 있어 내보낼 수 없어요';

  @override
  String get tavernPackDraftExport => '플레이 팩으로 내보내기';

  @override
  String tavernPackDraftExportSubtitle(int n) {
    return '이 초안의 캐릭터 정의와 전체 $n건의 변경 사항으로 새 .dshpack 파일을 만들어요';
  }

  @override
  String get tavernPackDraftId => '팩 ID';

  @override
  String get tavernPackDraftRoots => '포함할 상태 경로';

  @override
  String get tavernPackDraftRootsHint => '예: /hp /items (비워 두면 전체 포함)';

  @override
  String get tavernPackInstallMade => '이 기기에 설치';

  @override
  String get tavernPackCommitted => '변경 사항이 적용되었지만 후속 알림에 실패했어요';

  @override
  String get tavernPackVersionConflict => '같은 팩 ID와 버전 이름으로 다른 내용이 이미 존재해요. 새 버전 이름을 사용해 주세요';

  @override
  String get tavernPackRevisionConflict => '다른 곳에서 설정이 바뀌어 새로고침했어요. 이번 변경 사항을 다시 확인해 주세요';

  @override
  String get tavernPackOperationConflict => '이전 작업과 식별자가 겹쳤어요. 다시 시도해 주세요';

  @override
  String get tavernPackVersionNotFound => '이 버전을 찾을 수 없어요';

  @override
  String get tavernPackVersionRemoved => '철회된 버전이라 새로 선택할 수 없어요';

  @override
  String get tavernPackTimerConflict => '이번 업그레이드에서 스티키나 쿨다운 설정이 바뀌었어요. 일회성 상태를 함께 초기화하거나 새 인스턴스를 추가하세요.';

  @override
  String get tavernPackTargetGone => '수정하려는 캐릭터, 대화 또는 연결이 이미 사라졌어요';

  @override
  String get tavernPackAuthorityConflict => '캐릭터 출처가 바뀌었어요. 새로고침한 뒤 다시 확인해 주세요';

  @override
  String get tavernPackCastUnproven => '이 캐릭터가 이 팩에서 가져온 것인지 확인할 수 없어요';

  @override
  String get tavernPackCastOtherVersion => '연결된 캐릭터가 이 팩의 다른 버전에서 왔어요';

  @override
  String get tavernPackExportChanged => '내보내기 출처나 옵션이 바뀌었어요. 다시 미리보기 해 주세요';

  @override
  String get tavernScripts => '스크립트 라이브러리';

  @override
  String get tavernScriptsEmpty => '아직 전역 스크립트가 없어요';

  @override
  String get tavernScriptsEmptyMessage => 'Tavern Helper에서 내보낸 스크립트 JSON을 가져올 수 있어요. 켠 스크립트는 전체 페이지 캔버스에서 실행돼요.';

  @override
  String get tavernScriptsImport => '스크립트 가져오기';

  @override
  String tavernScriptsImported(int count) {
    return '스크립트 $count개를 라이브러리에 추가했어요';
  }

  @override
  String get tavernScriptsExportAll => '전체 내보내기';

  @override
  String get tavernScriptsOrder => '순서 변경';

  @override
  String get tavernScriptsOrderNote => '위에서 아래로 순서대로 실행돼요. 오른쪽 손잡이를 드래그해서 순서를 바꿀 수 있어요.';

  @override
  String tavernScriptCount(int count) {
    return '$count개';
  }

  @override
  String get tavernScriptUnnamed => '이름 없는 스크립트';

  @override
  String get tavernScriptOpenFolder => '폴더 열기';

  @override
  String get tavernScriptExport => '내보내기';

  @override
  String get tavernScriptDelete => '삭제';

  @override
  String tavernScriptDeleteTitle(String name) {
    return '\'$name\'을(를) 삭제할까요?';
  }

  @override
  String get tavernScriptDeleteMessage => '관련 변수와 버튼도 함께 삭제되며 되돌릴 수 없어요.';

  @override
  String get tavernChatScripts => '스크립트';

  @override
  String get tavernChatScriptsNote => '실행 순서대로';

  @override
  String get tavernScriptSourceGlobal => '전역';

  @override
  String get tavernScriptSourcePreset => '프리셋';

  @override
  String get tavernScriptSourceCard => '카드';

  @override
  String tavernChatScriptsSkipped(int count) {
    return '스크립트 $count개가 실행되지 않았어요';
  }

  @override
  String get updateCheck => '업데이트 확인';

  @override
  String get updateAutoCheck => '자동 업데이트 확인';

  @override
  String get updateAutoCheckDaily => '하루에 한 번 확인';

  @override
  String get updateTileDownloading => '다운로드 중';

  @override
  String updateTileDownloadingPercent(int percent) {
    return '다운로드 중 $percent%';
  }

  @override
  String get updateTileVerifying => '검증 중';

  @override
  String get updateTileReady => '설치 가능';

  @override
  String get updateTileInstalling => '설치 중';

  @override
  String updateTileSkipped(String version) {
    return '$version 건너뜀';
  }

  @override
  String updateTileNewVersion(String version) {
    return '새 버전 $version';
  }

  @override
  String get updateTileUpToDate => '최신 버전';

  @override
  String get updateTileUnavailable => '지금 확인할 수 없음';

  @override
  String get updateUpToDate => '최신 버전이에요';

  @override
  String get updateCheckUnavailable => '지금은 업데이트를 확인할 수 없어요. 잠시 후 다시 시도해 주세요';

  @override
  String get updateDownloadInterrupted => '다운로드가 중단되었어요';

  @override
  String get updateDownloadInterruptedMessage => '네트워크가 끊겼거나 너무 느려요. 다시 시도하면 이어서 내려받아요.';

  @override
  String get updateDownloadUnavailable => '다운로드 링크를 열 수 없어요';

  @override
  String get updateDownloadUnavailableMessage => '잠시 후 다시 시도하거나 릴리스 페이지에서 직접 내려받아 주세요.';

  @override
  String get updateChecksumFailed => '설치 파일 검증에 실패했어요';

  @override
  String get updateChecksumFailedMessage => '파일이 릴리스와 일치하지 않아 삭제했어요. 다시 시도해 주세요.';

  @override
  String get updateChecksumMissing => '검증 정보가 없어요';

  @override
  String get updateChecksumMissingMessage => '안전을 위해 앱 내 설치를 건너뛰었어요. 릴리스 페이지에서 직접 내려받아 설치해 주세요.';

  @override
  String get updateStorageWriteFailed => '설치 파일을 저장하지 못했어요';

  @override
  String get updateStorageWriteFailedMessage => '저장 공간이 가득 찼을 수 있어요. 공간을 확보한 뒤 다시 시도해 주세요.';

  @override
  String get updateFreeSpaceRetry => '저장 공간을 확보한 뒤 다시 시도해 주세요.';

  @override
  String updateSpaceRequired(String size) {
    return '약 $size의 여유 공간이 필요해요. 정리한 뒤 다시 시도해 주세요.';
  }

  @override
  String get updateSettingsOpenFailed => '시스템 설정을 열지 못했어요';

  @override
  String get updateSettingsOpenFailedMessage => '\'설정 → 앱 → DSH Go\'에서 \'출처를 알 수 없는 앱 설치\'를 허용한 뒤 돌아와 설치해 주세요.';

  @override
  String get updateInstallCancelled => '설치를 취소했어요';

  @override
  String get updateInstallCancelledMessage => '설치 파일은 그대로 남아 있어 언제든 다시 설치할 수 있어요.';

  @override
  String get updateInstallUnconfirmed => '설치 결과를 아직 확인하지 못했어요';

  @override
  String get updateInstallUnconfirmedMessage => '설치 파일은 보관되어 있어요. 시스템 알림을 확인한 뒤 다시 시도하거나 시스템 설치 프로그램으로 열어 주세요.';

  @override
  String get updateSignatureMismatch => '서명이 달라 덮어씌울 수 없어요';

  @override
  String get updateSignatureMismatchMessage =>
      '현재 설치된 버전의 서명이 달라요(주로 테스트 빌드). 기존 앱을 제거한 뒤 새 버전을 설치해야 해요.\n\n참고: 앱을 제거하면 모든 채팅, Linux 환경, 설정이 삭제돼요.';

  @override
  String get updateWrongPackage => 'DSH 설치 파일이 아니에요';

  @override
  String get updateWrongPackageMessage => '잘못된 파일이 다운로드되어 삭제했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get updateDowngradeBlocked => '이전 버전으로 다운그레이드할 수 없어요';

  @override
  String get updateDowngradeBlockedMessage => '이 기기에 설치된 DSH가 이 설치 파일보다 최신 버전이에요.';

  @override
  String get updateIncompatible => '이 기기와 호환되지 않아요';

  @override
  String get updateIncompatibleMessage => '설치 파일이 요구하는 Android 버전이나 프로세서 아키텍처가 이 기기와 맞지 않아요.';

  @override
  String get updatePackageCorrupt => '설치 파일이 손상되었어요';

  @override
  String get updatePackageCorruptMessage => '손상된 파일을 삭제했어요. 다시 다운로드해 주세요.';

  @override
  String get updateInstallBlocked => '설치가 차단되었어요';

  @override
  String get updateInstallBlockedMessage =>
      '시스템 팝업에서 설치를 허용해 주세요. 시스템이 바로 차단하는 경우(샤오미 등) 아래 \'설치 경로\'에서 Shizuku나 로컬 ADB를 사용하면 재서명 없이 설치할 수 있어요.';

  @override
  String get updateInstallIncomplete => '설치가 완료되지 않았어요';

  @override
  String get updateInstallIncompleteMessage => '다시 시도하거나 릴리스 페이지에서 직접 내려받아 주세요.';

  @override
  String updateBrowserOpenFailed(String host, String path) {
    return '브라우저를 열지 못했어요. 직접 $host$path 주소로 이동해 주세요';
  }

  @override
  String updateUpToDateVersion(String version) {
    return '최신 버전이에요 ($version)';
  }

  @override
  String updateCurrentVersion(String version) {
    return '현재 $version';
  }

  @override
  String get updateNewVersionFound => '새 버전 발견';

  @override
  String get updateReleaseNotes => '업데이트 내용';

  @override
  String get updateNoReleaseNotes => '이 버전의 업데이트 설명이 없어요.';

  @override
  String get updateInstallKeepsData => '설치하는 동안 DSH Go가 종료되지만 채팅과 설정은 그대로 유지돼요';

  @override
  String get updateNoCompatiblePackage => '이 기기에 맞는 설치 파일이 없어요';

  @override
  String get updateDownloading => '다운로드 중';

  @override
  String updateDownloadSource(String source) {
    return '$source 경유';
  }

  @override
  String get updateDownloadInBackgroundNote => '창을 닫아도 다운로드는 계속 진행돼요';

  @override
  String get updateVerifyingPackage => '설치 파일 검증 중…';

  @override
  String get updateVerifyingPackageNote => '파일이 공식 릴리스와 일치하는지 확인하고 있어요';

  @override
  String get updateInstalling => '설치 중…';

  @override
  String get updateConfirmInstallNote => '시스템 팝업에서 설치를 확인해 주세요';

  @override
  String get updatePackageDownloaded => '설치 파일 다운로드 완료';

  @override
  String get updateReadyToInstall => '검증을 통과했어요. 이제 설치할 수 있어요.';

  @override
  String get updateAllowInstall => 'DSH Go의 앱 설치 허용';

  @override
  String get updateAllowInstallMessage => '시스템 설정에서 \'출처를 알 수 없는 앱 설치\'를 켜고 돌아오면 설치가 자동으로 이어져요.';

  @override
  String get updateOpenReleasePage => '릴리스 페이지 열기';

  @override
  String get updateUpdateNow => '지금 업데이트';

  @override
  String get updateSkipVersion => '이 버전 건너뛰기';

  @override
  String get updateInstallWithSystem => '시스템 설치 프로그램으로 설치';

  @override
  String get updateSystemInstallerFailed => '시스템 설치 프로그램을 열지 못했어요';

  @override
  String get updateExportApk => '설치 파일 내보내기';

  @override
  String get updateExportApkTitle => '설치 파일을 내보낼까요?';

  @override
  String get updateExportApkMessage =>
      '검증된 설치 파일을 \'다운로드/DSH-Go\'로 복사해 MT Manager 등으로 재서명해 설치할 수 있게 해요.\n\n참고: 자체 서명은 공식 서명과 달라 이후 앱 내 업데이트마다 \'서명 불일치\'가 발생해 매번 직접 재서명해야 해요.\n\n단순 시스템 차단(샤오미 등)이라면 재서명이 필요 없는 \'설치 경로\'의 Shizuku나 로컬 ADB를 먼저 시도해 보세요.';

  @override
  String updateExportApkDone(String path) {
    return '\'다운로드/$path\'에 저장했어요';
  }

  @override
  String get updateExportApkFailed => '설치 파일을 내보내지 못했어요';

  @override
  String get updateStarProject => 'Star 누르기';

  @override
  String get updateCancelDownload => '다운로드 취소';

  @override
  String get updateDownloadInBackground => '백그라운드 다운로드';

  @override
  String get updateVerifying => '검증 중…';

  @override
  String get updateInstallingBusy => '설치 중…';

  @override
  String get updateOpenPermissionSettings => '켜러 가기';

  @override
  String updateNoAbiPackage(String abi) {
    return '이 릴리스에는 아직 $abi 설치 파일이 없어요. 릴리스 페이지를 확인해 주세요.';
  }

  @override
  String get updateNoPackage => '이 릴리스에는 아직 설치 파일이 없어요. 릴리스 페이지를 확인해 주세요.';

  @override
  String updateDownloadingPercent(int percent) {
    return '다운로드 중 $percent%';
  }

  @override
  String get updateDesktopInstallRestart => '설치 후 재시작';

  @override
  String get updateDesktopInstallingNote => '설치 프로그램을 시작하고 있습니다. 업데이트가 끝나면 앱이 자동으로 다시 열립니다.';

  @override
  String get updateDesktopOpenInstaller => '설치 프로그램 직접 열기';

  @override
  String get usageStatsTitle => '익명 사용 통계 보내기';

  @override
  String get usageStatsSection => 'DSH Go 개선';

  @override
  String get usageStatsFooter =>
      '기능 사용 횟수, 토큰 사용량, 기기/버전 정보만 집계하며 대화, 캐릭터 카드, 파일, 계정은 포함되지 않아요. Google ML Kit SDK 통계에는 영향을 주지 않아요.';

  @override
  String get usageNoticeBody => '대화나 개인 정보는 포함되지 않으며 언제든 끌 수 있어요';

  @override
  String get usageUpgradeNotice => 'DSH Go를 더 좋게 만들기 위해 익명 사용 통계 기능이 추가되었어요.\n대화나 개인 정보는 포함되지 않아요.';

  @override
  String get usageV4Welcome => '일별 기능 및 토큰 사용량만 집계하며 대화는 포함되지 않아요. 언제든 끌 수 있어요.';

  @override
  String get usageV4Notice => '일별 기능 사용량, 토큰 수, 오류 현황만 집계하며 대화는 포함되지 않아요.';

  @override
  String get usageUpgradeLearn => '자세히 보기';

  @override
  String get usageUpgradeOff => '끄기';

  @override
  String get usageStatsAndroidFooter => '익명 기능 통계를 전송해요(대화, 파일, 계정 제외). 끄면 Android에서는 기본 일일 활성 수만 집계해요.';

  @override
  String viewArtifactSaved(String value) {
    return '$value에 저장했어요';
  }

  @override
  String get viewDownloadFolder => '다운로드/';

  @override
  String get viewArtifactNoPreview => '미리 볼 수 없어요';

  @override
  String get viewArtifactNotText => '텍스트 파일이 아니에요';

  @override
  String get viewArtifactLarge => '파일 크기가 커요';

  @override
  String get viewArtifactMissing => '파일이 더 이상 없어요';

  @override
  String get viewArtifactNotFile => '파일이 아니에요';

  @override
  String get viewArtifactOpenFailed => '열 수 없어요';

  @override
  String get viewArtifactMore => '더 보기';

  @override
  String get viewWorkspace => '워크스페이스';

  @override
  String get viewArtifactEmpty => '빈 파일';

  @override
  String viewArtifactLines(int count) {
    return '파일이 커서 앞 $count줄만 표시해요';
  }

  @override
  String viewArtifactRows(int count) {
    return '앞 $count행만 표시해요';
  }

  @override
  String get viewArtifactColumns => '앞 200열만 표시해요';

  @override
  String viewArtifactWorksheet(int value) {
    return '시트 $value';
  }

  @override
  String get viewArtifactEmptySheet => '빈 시트';

  @override
  String get viewArtifactEmptyTable => '빈 표';

  @override
  String get viewArtifactConvertFailed => '변환하지 못했어요';

  @override
  String get viewArtifactConverting => 'PDF로 변환하는 중…';

  @override
  String get viewArtifactImageFailed => '이미지를 표시할 수 없어요';

  @override
  String get viewArtifactPhoneOpen => '휴대폰의 다른 앱으로 열기';

  @override
  String get viewArtifactPdfFailed => '이 PDF를 열 수 없어요. 다른 앱으로 시도해 보세요.';

  @override
  String viewArtifactPages(int count) {
    return '총 $count페이지';
  }

  @override
  String viewArtifactPage(int value) {
    return '$value페이지';
  }

  @override
  String get viewBalanceInvalidKey => '키가 유효하지 않아 잔액을 조회할 수 없어요';

  @override
  String get viewBalancePrefix => '잔액 ';

  @override
  String get viewBalanceLowSuffix => ' · 잔액 부족';

  @override
  String get viewBalanceUnavailableSuffix => ' · 호출 불가';

  @override
  String get viewBalanceTopUp => '충전';

  @override
  String get viewBalanceTitle => 'DeepSeek 잔액';

  @override
  String get viewBalanceKeyRequired => 'API 키를 입력하면 잔액을 조회할 수 있어요';

  @override
  String get viewBalanceKeyInvalid => 'API 키가 유효하지 않아 잔액을 조회할 수 없어요';

  @override
  String viewBalancePaid(String value) {
    return '충전 $value';
  }

  @override
  String viewBalanceGranted(String value) {
    return '보너스 $value';
  }

  @override
  String get viewBalanceLow => '잔액 부족';

  @override
  String get viewBalanceUnavailable => '호출 불가';

  @override
  String get viewBalanceChecking => '잔액 조회 중…';

  @override
  String get viewBalanceCheckFailed => '지금은 잔액을 조회할 수 없어요';

  @override
  String get viewBalanceNoAlert => '끄기';

  @override
  String get viewBalanceBannerHidden => '이번 실행 동안은 잔액 알림을 표시하지 않아요';

  @override
  String get viewBalanceTurnOff => '알림 끄기';

  @override
  String viewBalanceBelow(String value) {
    return '$value 미만';
  }

  @override
  String get viewBalanceAlert => '잔액 부족 알림';

  @override
  String get viewBalanceThreshold => '알림 기준';

  @override
  String get viewBalanceGoTopUp => '충전하기';

  @override
  String viewBalanceRemaining(String value) {
    return '잔액이 $value밖에 남지 않았어요';
  }

  @override
  String get viewBalanceModelDisabled => '잔액이 부족해 모델이 비활성화되었어요';

  @override
  String get viewBalanceRestore => '충전하면 다시 사용할 수 있어요';

  @override
  String get viewUiIncomplete => '뷰 생성이 끝나지 않았어요';

  @override
  String get viewUiInvalid => '이 뷰의 형식이 올바르지 않아요';

  @override
  String get viewUiResend => '다시 보내기 요청';

  @override
  String viewChartUnit(String value) {
    return '단위: $value';
  }

  @override
  String viewChartSeries(int value) {
    return '시리즈 $value';
  }

  @override
  String get viewChartTotal => '합계';

  @override
  String get viewChartBar => '막대 차트';

  @override
  String get viewChartHorizontalBar => '가로 막대 차트';

  @override
  String get viewChartLine => '꺾은선 차트';

  @override
  String get viewChartDonut => '도넛 차트';

  @override
  String viewUiResendMessage(Object value) {
    return '이전 dsh-ui 뷰를 표시할 수 없어요: $value. 수정해서 다시 보내 주세요.';
  }

  @override
  String viewUiBytesLimit(int first, int second) {
    return '뷰 크기가 $first바이트로 상한($second바이트)을 초과했어요';
  }

  @override
  String get viewUiEmptyCode => '코드 블록이 비어 있어요';

  @override
  String viewUiInvalidJson(String message) {
    return '올바른 JSON이 아니에요 ($message)';
  }

  @override
  String get viewUiJsonRepaired => '주석이나 후행 쉼표는 무시했어요';

  @override
  String get viewUiExpectedObject => '컴포넌트 객체여야 해요';

  @override
  String viewUiDepthLimit(int first, int second) {
    return '중첩 깊이 $first단계로 상한($second단계)을 초과했어요';
  }

  @override
  String get viewUiMissingType => 'type이 없어요';

  @override
  String viewUiUnknownComponent(String value) {
    return '알 수 없는 컴포넌트 \'$value\'';
  }

  @override
  String viewUiAvailableTypes(String first, String second) {
    return '$first; 사용 가능: $second';
  }

  @override
  String viewUiExpectedChildren(int limit) {
    return '1개에서 $limit개 사이의 컴포넌트 배열이어야 해요';
  }

  @override
  String viewUiHiddenItems(int count) {
    return '일부 생략됨: $count개 항목이 표시되지 않았어요';
  }

  @override
  String viewUiNodeLimit(int first, int second) {
    return '컴포넌트 $first개를 초과해 뒤 $second개 항목을 생략했어요';
  }

  @override
  String viewUiChildLimit(int first, int second) {
    return '$first개 항목을 초과해 뒤 $second개 항목을 생략했어요';
  }

  @override
  String get viewUiExpectedString => '문자열이어야 해요';

  @override
  String viewUiTextLimit(int first, int second) {
    return '$first자로 상한($second자)을 초과했어요';
  }

  @override
  String get viewUiTextTruncated => '일부 생략됨: 텍스트가 너무 길어요';

  @override
  String get viewUiExpectedFinite => '유한한 숫자여야 해요';

  @override
  String get viewUiYes => '예';

  @override
  String get viewUiNo => '아니요';

  @override
  String get viewUiExpectedStringNumber => '문자열 또는 숫자여야 해요';

  @override
  String viewUiUnknownTone(String value) {
    return '알 수 없는 tone \'$value\' 설정은 무시했어요. 사용 가능: good, warn, bad';
  }

  @override
  String viewUiUnknownChart(String value) {
    return '알 수 없는 차트 유형 \'$value\' 대신 막대 차트로 표시해요. 사용 가능: bar, hbar, line, donut';
  }

  @override
  String get viewUiExpectedCategories => '비어 있지 않은 라벨 배열이어야 해요';

  @override
  String viewUiCategoryLimit(int first, int second) {
    return '카테고리 $first개로 상한($second개)을 초과했어요';
  }

  @override
  String viewUiFirstPoints(int limit) {
    return '앞 $limit개 점만 표시해요';
  }

  @override
  String viewUiExpectedSeries(String shape) {
    return '각 항목이 $shape 형식인 비어 있지 않은 배열이어야 해요';
  }

  @override
  String get viewUiSkippedSeries => '숫자 배열이어야 해서 이 시리즈는 건너뛰었어요';

  @override
  String viewUiValuesCategories(int first, int second) {
    return '카테고리 $second개에 값 $first개가 있어 남는 값은 버리고 부족한 값은 비워 두었어요';
  }

  @override
  String viewUiNonFiniteValues(int count) {
    return '유한한 숫자가 아닌 값 $count개는 비워 두었어요';
  }

  @override
  String get viewUiNoSeries => '표시할 수 있는 데이터 시리즈가 없어요';

  @override
  String viewUiDonutSeries(int count) {
    return '도넛 차트는 시리즈 1개만 표시하므로 나머지 $count개는 무시했어요';
  }

  @override
  String get viewUiFirstSeries => '첫 번째 시리즈만 표시해요';

  @override
  String viewUiSeriesLimit(int first, int second) {
    return '시리즈 $first개로 상한($second개)을 초과했어요';
  }

  @override
  String viewUiFirstSeriesCount(int limit) {
    return '앞 $limit개 시리즈만 표시해요';
  }

  @override
  String get viewUiNoFiniteValues => '유한한 숫자가 하나도 없어요';

  @override
  String viewUiTruncated(String value) {
    return '일부 생략됨: $value';
  }

  @override
  String viewUiExpectedCompare(int limit, String shape) {
    return '각 항목이 $shape 형식인 2개에서 $limit개 사이의 배열이어야 해요';
  }

  @override
  String viewUiItemLimit(int first, int second) {
    return '항목 $first개로 상한($second개)을 초과했어요';
  }

  @override
  String viewUiFirstItems(int limit) {
    return '앞 $limit개 항목만 표시해요';
  }

  @override
  String viewUiSkippedCompare(String shape) {
    return '$shape 형식이어야 해서 이 항목은 건너뛰었어요';
  }

  @override
  String get viewUiSkippedItemLabel => '비어 있지 않은 문자열이어야 해서 이 항목은 건너뛰었어요';

  @override
  String viewUiRowLimit(int first, int second) {
    return '$first행으로 상한($second행)을 초과했어요';
  }

  @override
  String get viewUiSkippedRow => '[이름, 값] 형식이어야 해서 이 행은 건너뛰었어요';

  @override
  String get viewUiNoItems => '표시할 수 있는 항목이 없어요';

  @override
  String viewUiFirstRows(int limit) {
    return '항목당 앞 $limit행만 표시해요';
  }

  @override
  String viewUiExpectedSteps(String shape) {
    return '각 항목이 $shape 형식인 비어 있지 않은 배열이어야 해요';
  }

  @override
  String viewUiStepLimit(int first, int second) {
    return '$first단계로 상한($second단계)을 초과했어요';
  }

  @override
  String viewUiFirstSteps(int limit) {
    return '일부 생략됨: 앞 $limit단계만 표시해요';
  }

  @override
  String viewUiSkippedStep(String shape) {
    return '$shape 형식이어야 해서 이 단계는 건너뛰었어요';
  }

  @override
  String viewUiUnknownStatus(String value) {
    return '알 수 없는 상태 \'$value\' 대신 todo로 표시해요. 사용 가능: done, current, todo, failed';
  }

  @override
  String get viewUiNoSteps => '표시할 수 있는 단계가 없어요';

  @override
  String viewUiUnknownCalloutTone(String value) {
    return '알 수 없는 tone \'$value\' 대신 info로 표시해요. 사용 가능: info, good, warn, bad';
  }

  @override
  String viewUiExpectedOptions(int limit, String shape) {
    return '각 항목이 $shape 형식인 1개에서 $limit개 사이의 옵션 배열이어야 해요';
  }

  @override
  String viewUiOptionLimit(int first, int second) {
    return '옵션 $first개로 상한($second개)을 초과했어요';
  }

  @override
  String viewUiFirstOptions(int limit) {
    return '일부 생략됨: 앞 $limit개 옵션만 표시해요';
  }

  @override
  String viewUiDuplicateLabel(String value) {
    return '중복된 label \'$value\' 항목은 건너뛰었어요';
  }

  @override
  String get viewUiNoOptions => '사용할 수 있는 옵션이 없어요';

  @override
  String viewUiSummaryBody(String value) {
    return '[뷰] $value';
  }

  @override
  String viewUiSummaryTitleBody(String first, String second) {
    return '[뷰] $first: $second';
  }

  @override
  String get viewUiSummaryInvalid => '[뷰] (형식 오류로 표시할 수 없음)';

  @override
  String viewUiSummaryText(String value) {
    return '텍스트: $value';
  }

  @override
  String viewUiSummaryChart(String summary) {
    return '차트: $summary';
  }

  @override
  String viewUiSummaryCompare(String value) {
    return '비교: $value';
  }

  @override
  String viewUiSummarySteps(String value) {
    return '단계: $value';
  }

  @override
  String viewUiSummaryCallout(String value) {
    return '안내: $value';
  }

  @override
  String viewUiSummaryOptions(String value) {
    return '옵션: $value';
  }

  @override
  String viewUiSummaryConfirm(String first, String second) {
    return '확인: $first/$second';
  }

  @override
  String viewUiReplyChoice(String value) {
    return '선택: $value';
  }

  @override
  String viewUiReplyConfirm(String value) {
    return '확인: $value';
  }

  @override
  String viewUiReplyCancel(String value) {
    return '취소: $value';
  }

  @override
  String viewUiReplyOther(String value) {
    return '기타: $value';
  }

  @override
  String get viewUiFreeTextHint => '기타 (직접 입력)';

  @override
  String viewUiChosenOther(String value) {
    return '입력함: $value';
  }

  @override
  String viewUiChosen(String value) {
    return '선택됨: $value';
  }

  @override
  String get viewUiConfirmed => '확인됨';

  @override
  String viewUiConfirmedValue(String value) {
    return '확인됨: $value';
  }

  @override
  String viewUiCancelledValue(String value) {
    return '취소됨: $value';
  }

  @override
  String get viewUiReplied => '응답함';

  @override
  String get viewUiGenerating => '뷰 생성 중';

  @override
  String get viewUiReplyAfterEnd => '답변이 끝나면 선택할 수 있어요';

  @override
  String get viewUiExpired => '만료됨';

  @override
  String get viewUiNotStarted => '시작 전';

  @override
  String get viewUiMultiple => '복수 선택 가능';

  @override
  String get viewSuggestWorkspace => '워크스페이스 둘러보기';

  @override
  String get viewSuggestWorkspacePrompt => '워크스페이스에 지금 어떤 파일과 프로젝트가 있는지 확인하고 간단히 소개해 주세요.';

  @override
  String get viewSuggestWordCount => '간단한 스크립트 작성';

  @override
  String get viewSuggestWordCountPrompt => '텍스트 파일에서 가장 많이 등장하는 단어 20개를 집계하는 Python 스크립트를 작성하고 실행해서 결과를 보여 주세요.';

  @override
  String get viewSuggestNode => '새 프로젝트 만들기';

  @override
  String get viewSuggestNodePrompt => '워크스페이스에 새 Node.js 프로젝트를 만들고 TypeScript와 최소 단위의 테스트를 설정해 주세요.';

  @override
  String get viewSuggestGit => 'Git 설명 듣기';

  @override
  String get viewSuggestGitPrompt => '구체적인 예시를 들어 git rebase와 git merge의 차이점과 각각 언제 사용하면 좋은지 설명해 주세요.';

  @override
  String get viewSuggestWorkspaceHint => '파일과 프로젝트 목록 보기';

  @override
  String get viewSuggestWordCountHint => '단어 빈도 집계 후 실행';

  @override
  String get viewSuggestNodeHint => '테스트 포함 Node.js';

  @override
  String get viewSuggestGitHint => 'rebase와 merge 비교';

  @override
  String get viewTipNext => '다음 팁';

  @override
  String viewTipLabel(String value) {
    return '팁: $value';
  }

  @override
  String get viewTipSteer => '생성 중에 전송 버튼을 길게 누르면 방향을 조절하거나 대기열에 추가하거나 중단할 수 있어요';

  @override
  String get viewTipMidRun => 'AI가 작업하는 중에도 메시지를 보낼 수 있고, 다음 단계에서 바로 반영해요';

  @override
  String get viewTipSlash => '/를 입력하면 컨텍스트 압축, 모델 전환 같은 명령을 불러올 수 있어요';

  @override
  String get viewTipMention => '@를 입력하면 워크스페이스 파일이나 다른 채팅을 바로 참조할 수 있어요';

  @override
  String get viewTipReplyMenu => 'AI 답변을 길게 누르면 복사, 인용 또는 다시 생성할 수 있어요';

  @override
  String get viewTipEditResend => '내 메시지를 길게 누르면 수정해서 다시 보낼 수 있으며 원래 대화는 그대로 남아요';

  @override
  String get viewTipQuote => '답변의 일부를 선택하고 \'인용\'을 탭하면 그 부분만 이어서 질문할 수 있어요';

  @override
  String get viewTipTitleDetails => '상단의 채팅 제목을 탭하면 변경 사항, 파일, 터미널을 볼 수 있어요';

  @override
  String get viewTipContextRing => '+ 버튼 바깥의 링은 컨텍스트 사용량이에요. 탭하면 자세히 볼 수 있어요';

  @override
  String get viewTipDrawerMenu => '사이드바에서 채팅을 길게 누르면 고정, 이름 변경 또는 보관할 수 있어요';

  @override
  String get viewTipSearch => '전체 텍스트 검색을 지원하는 호스트에서는 제목뿐 아니라 채팅 내용까지 함께 검색할 수 있어요';

  @override
  String get viewTipSettingsSearch => '사이드바의 설정 버튼을 길게 누르면 설정 항목을 바로 검색할 수 있어요';

  @override
  String get viewTipQuickPanel => '채팅 화면에서 왼쪽으로 스와이프하면 빠른 패널이 열려요';

  @override
  String get viewTipFolderNewChat => '사이드바의 폴더를 길게 누르면 그 안에서 바로 새 채팅을 시작할 수 있어요';

  @override
  String get viewTipSwitchHost => '사이드바 하단의 호스트 이름을 탭하면 컴퓨터의 DSH로 전환할 수 있어요';

  @override
  String get viewTipPasteImage => '키보드의 스크린샷이나 스티커를 입력창에 바로 붙여넣을 수 있어요';

  @override
  String get viewTipLauncher => '앱 아이콘을 길게 누르면 바로 음성으로 질문하거나 새 채팅을 시작할 수 있어요';

  @override
  String get viewTipPetBubble => '펫이 말풍선을 띄웠을 때 탭하면 기다리고 있는 채팅으로 바로 이동해요';

  @override
  String get viewTipPetPlay => '펫을 세 번 연달아 탭하면 간지럼을 태우고, 길게 누르면 다른 펫으로 바꿀 수 있어요';

  @override
  String get viewTipActivityStrip => '생성 중에 상태 표시줄을 탭하면 이번 턴의 전체 진행 기록을 볼 수 있어요';

  @override
  String get viewTipImageZoom => '이미지를 볼 때 두 번 탭하거나 두 손가락으로 확대/축소하고, 길게 누르면 저장할 수 있어요';

  @override
  String get viewTipQueuedRecall => '대기열에 있는 메시지는 입력창으로 되돌려 다시 수정할 수 있어요';

  @override
  String get viewTipKeyboard => '키보드를 연결했을 때 Ctrl+Enter로 전송하고, Esc를 두 번 누르면 중지해요';

  @override
  String get viewTipShareIn => '다른 앱에서 텍스트나 이미지를 DSH Go로 공유하면 바로 새 채팅을 시작해요';

  @override
  String get viewTipShareSelect => '채팅을 공유할 때 길게 누른 채 드래그하면 여러 메시지를 한 번에 선택할 수 있어요';

  @override
  String get viewTipChartDrag => '답변 속 차트를 좌우로 드래그하면 각 지점의 값을 볼 수 있어요';

  @override
  String get viewTipCopyPath => '변경 사항 카드에서 파일을 길게 누르면 경로를 복사할 수 있어요';

  @override
  String get viewTipCompanion => '\'컴패니언 하우스\'는 호스트 전환 패널 안에 있어요';

  @override
  String get viewTipAnswerInline => 'AI가 질문할 때는 입력창에 바로 답을 입력하면 돼요';

  @override
  String get viewTipWallpaper => '배경화면은 드래그와 확대/축소는 물론 흐림 효과와 밝기도 조절할 수 있어요';

  @override
  String get viewTipModelHere => '이 채팅에만 적용되는 모델, 프리셋, 권한을 여기서 바로 바꿀 수 있어요';

  @override
  String get viewNewChatFolder => '폴더';

  @override
  String get viewNewChatPresetTitle => '이 채팅의 프리셋';

  @override
  String get viewNewChatPermissionTitle => '이 채팅의 권한';

  @override
  String get viewNewChatDefault => '기본값';

  @override
  String get viewNewChatUnavailable => '사용 불가';

  @override
  String get viewNewChatChange => '변경';

  @override
  String get viewNewChatModesFailed => '프리셋이나 권한을 설정하지 못해 메시지를 보내지 않았어요';

  @override
  String get viewGreetingMorning => '좋은 아침이에요';

  @override
  String get viewGreetingNoon => '좋은 오후예요';

  @override
  String get viewGreetingAfternoon => '좋은 오후예요';

  @override
  String get viewGreetingEvening => '좋은 저녁이에요';

  @override
  String get viewGreetingNight => '늦은 밤이에요';

  @override
  String get viewEmptySubtitle => '오늘은 무엇을 해볼까요?';

  @override
  String get viewEmptyStarting => '엔진 시작 중…';

  @override
  String get viewEmptyConnecting => '엔진 연결 중…';

  @override
  String get viewEmptyDisconnected => '엔진이 연결되지 않았어요';

  @override
  String get viewEmptyReconnect => '다시 연결';

  @override
  String viewEmptyWorkspace(String value) {
    return '\'$value\'에서';
  }

  @override
  String get viewEmptySwitchWorkspace => '워크스페이스 전환';

  @override
  String get viewEmptyHostDefaultDirectory => '호스트 기본 폴더';

  @override
  String get viewScheduleTitle => '자동화 작업';

  @override
  String get viewScheduleRefreshFailed => '새로고침하지 못했어요';

  @override
  String get viewScheduleNone => '진행 중인 자동화 작업이 없어요';

  @override
  String viewScheduleNext(String value) {
    return '다음 $value';
  }

  @override
  String get viewScheduleUntitled => '제목 없는 작업';

  @override
  String get viewScheduleSendFailed => '전송하지 못했어요';

  @override
  String get viewScheduleEnded => '종료됨';

  @override
  String get viewScheduleUpcoming => '다음 예정';

  @override
  String get viewScheduleSending => '전송 중…';

  @override
  String get viewScheduleRunNow => '지금 실행';

  @override
  String get viewScheduleManage => '관리';

  @override
  String viewScheduleToday(String value) {
    return '오늘 $value';
  }

  @override
  String viewScheduleTomorrow(String value) {
    return '내일 $value';
  }

  @override
  String viewScheduleYesterday(String value) {
    return '어제 $value';
  }

  @override
  String viewScheduleWeekday(String first, String second) {
    return '$first요일 $second';
  }

  @override
  String get viewScheduleDue => '곧 실행';

  @override
  String viewScheduleDaysAhead(int count) {
    return '$count일 후';
  }

  @override
  String viewScheduleDaysOverdue(int count) {
    return '$count일 지남';
  }

  @override
  String viewScheduleSingleLabel(String title) {
    return '자동화 작업: $title';
  }

  @override
  String viewScheduleCountLabel(int count) {
    return '자동화 작업 $count개';
  }

  @override
  String get viewModelSelect => '모델 선택';

  @override
  String get viewModelThinkingOff => '끔';

  @override
  String get viewModelThinkingMinimal => '최소';

  @override
  String get viewModelThinkingLow => '낮음';

  @override
  String get viewModelThinkingMedium => '보통';

  @override
  String get viewModelThinkingHigh => '높음';

  @override
  String get viewModelThinkingMax => '최대';

  @override
  String viewModelLabel(String value) {
    return '모델: $value';
  }

  @override
  String viewModelEffortLabel(String value) {
    return '사고 깊이 $value';
  }

  @override
  String get viewModelLoadFailed => '모델 목록을 불러오지 못했어요';

  @override
  String get viewModelDisconnected => '엔진에 연결되지 않았어요';

  @override
  String get viewModelConnectHint => '연결하면 모델을 선택할 수 있어요';

  @override
  String get viewModelEffort => '사고 깊이';

  @override
  String get viewModelKeyRequired => 'API 키가 필요해요';

  @override
  String get viewModelProvidersHint => 'DeepSeek 및 기타 모델 제공업체를 지원해요';

  @override
  String get viewModelEnterKey => 'API 키 입력';

  @override
  String get viewModelAddProvider => '제공업체 추가';

  @override
  String get viewModelNone => '사용 가능한 모델이 없어요';

  @override
  String get viewModelKeyHint => '키가 아직 활성화되지 않았거나 만료되었을 수 있어요';

  @override
  String get viewModelManageProviders => '제공업체 관리';

  @override
  String get viewContinuePrompt => '첨부된 대화를 이어서 진행해 주세요:';

  @override
  String viewContinueRange(int first, int second, int third) {
    return '총 $third턴 중 $first–$second턴';
  }

  @override
  String viewContinueHeader(String value) {
    return '> 공유된 DSH Go 채팅 · $value\n';
  }

  @override
  String get viewContinueUser => '\n## 사용자\n\n';

  @override
  String viewImageCount(int count) {
    return '이미지 $count장';
  }

  @override
  String viewContinueAttachments(String value) {
    return '\n(첨부 파일: $value)\n';
  }

  @override
  String get viewContinueAssistant => '\n## 어시스턴트\n\n';

  @override
  String get viewContinueInterrupted => '\n(응답이 중단됨)\n';

  @override
  String get viewContinueFailed => '(실패)';

  @override
  String get viewContinueDeclined => '(거부됨)';

  @override
  String get viewContinueCancelled => '(취소됨)';

  @override
  String get viewLinkWeek => '7일';

  @override
  String get viewLinkMonth => '30일';

  @override
  String get viewLinkForever => '영구';

  @override
  String get viewShareChat => '채팅';

  @override
  String get viewShareNoPermission => '저장소 권한이 없어 저장하지 못했어요';

  @override
  String get viewShareOpenFailed => '공유 화면을 열지 못했어요';

  @override
  String get viewShareLinkFailed => '링크를 생성하지 못했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String viewShareLinkText(String first, String second) {
    return '\'$first\' · DSH Go 채팅\n$second';
  }

  @override
  String get viewShareEmpty => '이 채팅에는 아직 내용이 없어요';

  @override
  String viewShareMessageCount(int count) {
    return '메시지 $count개';
  }

  @override
  String viewShareToolCount(int count) {
    return '도구 호출 $count회';
  }

  @override
  String get viewShareFileHint => 'DSH Go에서 다시 보고 대화를 이어갈 수 있어요';

  @override
  String get viewShareWebHint => '오프라인에서도 모든 브라우저에서 열 수 있어요';

  @override
  String get viewShareMarkdownHint => '일반 텍스트로 어디서나 읽을 수 있어요';

  @override
  String get viewShareLinkHint => '종단 간 암호화되어 서버에서 내용을 볼 수 없어요';

  @override
  String get viewSharePreview => '미리보기';

  @override
  String get viewShareWhole => '전체 채팅';

  @override
  String get viewShareScopeReply => '이 답변';

  @override
  String get viewShareScopePicked => '선택한 메시지';

  @override
  String get viewShareThinking => '사고 과정';

  @override
  String get viewShareIncludeTools => '도구 호출';

  @override
  String get viewShareChatFile => '채팅 파일';

  @override
  String get viewShareWebPage => '웹 페이지';

  @override
  String get viewShareLink => '링크';

  @override
  String get viewShareAsImage => '이미지';

  @override
  String get viewShareAsFile => '파일';

  @override
  String get viewShareAsText => '텍스트';

  @override
  String get viewShareRedacted => '비밀 정보 숨김';

  @override
  String get viewShareAdjust => '편집';

  @override
  String viewShareTooLarge(int value) {
    return '$value MB를 초과했어요. 선택 범위를 줄여 주세요.';
  }

  @override
  String get viewShareCreateLink => '링크 생성';

  @override
  String get viewShareStop => '공유 중지';

  @override
  String get viewShareStopTitle => '공유를 중지할까요?';

  @override
  String get viewShareStopped => '공유를 중지했어요';

  @override
  String get viewQrCode => 'QR 코드';

  @override
  String viewShareTurn(int value) {
    return '$value턴';
  }

  @override
  String get viewReplayContinue => '채팅 이어가기';

  @override
  String viewReplayTurns(int first, int second) {
    return '$first–$second턴';
  }

  @override
  String viewReplaySeconds(int count) {
    return '$count초';
  }

  @override
  String viewReplayMinutes(int count) {
    return '$count분';
  }

  @override
  String get viewReplayFull => '전체 내용';

  @override
  String get viewReplayPause => '일시정지';

  @override
  String get viewReplayRestart => '다시 재생';

  @override
  String get viewReplayPlay => '재생';

  @override
  String viewReplaySpeed(int value) {
    return '속도 $value×';
  }

  @override
  String get viewTemplatePaper => '페이퍼';

  @override
  String get viewTemplateGlass => '글래스';

  @override
  String get viewTemplateCard => '카드';

  @override
  String get viewShareProjectQr => '프로젝트 QR 코드';

  @override
  String get viewShareBrandLine => '휴대폰 속 DSH · 스캔해서 받기';

  @override
  String get viewShareBrandLineNoQr => '휴대폰 속 DSH';

  @override
  String viewShareSteps(int count) {
    return '$count단계';
  }

  @override
  String get viewShareWebSearch => '웹 검색';

  @override
  String get viewShareOpenPage => '웹 페이지 열기';

  @override
  String get viewShareRunCommand => '명령 실행';

  @override
  String get viewShareReadFile => '파일 보기';

  @override
  String get viewShareEditFile => '파일 수정';

  @override
  String get viewShareSubagent => '서브 에이전트';

  @override
  String get viewShareSkill => '스킬 사용';

  @override
  String get viewSharePresentFiles => '파일 전달';

  @override
  String get viewShareWorkflow => '워크플로';

  @override
  String get viewSharePlugin => '플러그인 호출';

  @override
  String get viewShareStars => '스타';

  @override
  String viewSharePluginTitle(String value) {
    return 'DSH 플러그인 \'$value\'';
  }

  @override
  String viewShareInstallCommand(String value) {
    return '설치: dsh plugin add $value';
  }

  @override
  String viewSharePhoneInstall(String value) {
    return '휴대폰에서 바로 설치: $value';
  }

  @override
  String get viewShareImages => '이미지';

  @override
  String get viewSharePickMessages => '메시지 선택';

  @override
  String viewShareDoneCount(int count) {
    return '완료 ($count)';
  }

  @override
  String get viewShareImageMarker => '[이미지]';

  @override
  String viewShareImagesMarker(int count) {
    return '[이미지 $count장]';
  }

  @override
  String get viewShareYou => '나';

  @override
  String get viewShareImageFailed => '이미지를 생성하지 못했어요. 다시 시도해 주세요.';

  @override
  String get viewShareQuestion => '질문';

  @override
  String get viewShareModelSteps => '모델 및 과정';

  @override
  String get viewShareImagePreview => '공유 이미지 미리보기';

  @override
  String get viewShareSaveImage => '이미지 저장';

  @override
  String viewScheduleHoursAhead(int count) {
    return '$count시간 후';
  }

  @override
  String viewScheduleHoursOverdue(int count) {
    return '$count시간 지남';
  }

  @override
  String viewScheduleMinutesAhead(int count) {
    return '$count분 후';
  }

  @override
  String viewScheduleMinutesOverdue(int count) {
    return '$count분 지남';
  }

  @override
  String viewScheduleSecondsAhead(int count) {
    return '$count초 후';
  }

  @override
  String viewScheduleSecondsOverdue(int count) {
    return '$count초 지남';
  }

  @override
  String viewScheduleDate(String date, String clock) {
    return '$date $clock';
  }

  @override
  String viewScheduleYearDate(String year, String date, String clock) {
    return '$year년 $date $clock';
  }

  @override
  String viewScheduleWeekdayName(String day) {
    String _temp0 = intl.Intl.selectLogic(day, {
      '1': '월',
      '2': '화',
      '3': '수',
      '4': '목',
      '5': '금',
      '6': '토',
      'other': '일',
    });
    return '$_temp0';
  }

  @override
  String viewReplayDate(String month, int day) {
    return '$month월 $day일';
  }

  @override
  String viewReplayHours(int count) {
    return '$count시간';
  }

  @override
  String viewReplayHoursMinutes(int hours, int minutes) {
    return '$hours시간 $minutes분';
  }

  @override
  String viewUiHundredMillion(String value) {
    return '$value억';
  }

  @override
  String viewUiTenThousand(String value) {
    return '$value만';
  }

  @override
  String viewUiMillion(String value) {
    return '${value}M';
  }

  @override
  String get viewListSeparator => ', ';

  @override
  String get viewAttachmentSeparator => ', ';

  @override
  String viewUiInvalidJsonOffset(String message, int offset) {
    return '올바른 JSON이 아니에요 ($message, $offset번째 문자 부근)';
  }

  @override
  String get viewUiUnavailableChart => '차트를 표시할 수 없어요';

  @override
  String get viewUiUnavailableMetric => '지표를 표시할 수 없어요';

  @override
  String get viewUiUnavailableCompare => '비교 내용을 표시할 수 없어요';

  @override
  String get viewUiUnavailableSteps => '단계를 표시할 수 없어요';

  @override
  String get viewUiUnavailableCallout => '안내를 표시할 수 없어요';

  @override
  String get viewUiUnavailableOptions => '옵션을 표시할 수 없어요';

  @override
  String get viewUiUnavailableConfirm => '확인 항목을 표시할 수 없어요';

  @override
  String get viewUiUnavailableText => '텍스트를 표시할 수 없어요';

  @override
  String get viewUiUnavailableGroup => '이 그룹을 표시할 수 없어요';

  @override
  String get viewUiUnavailablePart => '이 부분을 표시할 수 없어요';

  @override
  String viewScheduleSingleNextLabel(String title, String when) {
    return '자동화 작업: $title, 다음 $when';
  }

  @override
  String viewScheduleCountNextLabel(int count, String when) {
    return '자동화 작업 $count개, 다음 $when';
  }

  @override
  String get viewUiSkippedStepLabel => '문자열이어야 해서 이 단계는 건너뛰었어요';

  @override
  String viewLabeledValue(String label, String value) {
    return '$label: $value';
  }

  @override
  String viewDescribedValue(String label, String description) {
    return '$label, $description';
  }

  @override
  String get viewSemicolonSeparator => '; ';

  @override
  String viewChartSemantics(String kind, String data) {
    return '$kind. $data';
  }

  @override
  String viewMetricSemantics(String label, String value) {
    return '$label $value';
  }

  @override
  String viewMetricCaptionSemantics(String label, String value, String caption) {
    return '$label $value, $caption';
  }

  @override
  String viewScheduleZone(String rule, String city, String offset) {
    return '$rule ($city · $offset)';
  }

  @override
  String viewContinueNotice(String text) {
    return '\n($text)\n';
  }

  @override
  String viewShareAltMarker(String alt) {
    return '[$alt]';
  }

  @override
  String get viewModelThinkingXhigh => '매우 높음';

  @override
  String viewUiDialectWebOnly(String kind) {
    return '$kind · DSH Web에서 보기';
  }

  @override
  String get viewUiDialectKindInteractive => '인터랙티브 콘텐츠';

  @override
  String get viewUiDialectKindChart => '차트';

  @override
  String get viewUiDialectKindDiagram => '다이어그램';

  @override
  String get viewUiDialectKindImage => '이미지';

  @override
  String get viewUiDialectKindAudio => '오디오';

  @override
  String get viewUiDialectKindVideo => '동영상';

  @override
  String get viewUiDialectKindScene => '3D 장면';

  @override
  String get viewUiDialectKindFiles => '파일 트리';

  @override
  String get viewUiDialectKindMap => '지도';

  @override
  String get viewUiDialectKindOther => '이 부분';

  @override
  String get viewUiDialectInvalid => '이 콘텐츠는 DSH Web에서 볼 수 있어요';

  @override
  String get viewUiDialectNote => 'DSH Web에서 보기';

  @override
  String get viewShowSource => '소스 보기';

  @override
  String get viewShowRendered => '결과 보기';

  @override
  String get viewPageClosed => '페이지가 닫혔어요';

  @override
  String get viewPreviewBackdrop => '배경 변경';

  @override
  String get viewAudioUnsupported => '이 기기에서는 이 오디오를 바로 재생할 수 없어요';

  @override
  String viewZipSummary(int count, String size) {
    return '파일 $count개 · 압축 해제 시 $size';
  }

  @override
  String get viewZipFilter => '파일 필터링';

  @override
  String get viewZipNoMatch => '일치하는 파일이 없어요';

  @override
  String get viewZipEmpty => '압축 파일이 비어 있어요';

  @override
  String get viewZipUnreadable => '압축 파일의 목록을 읽을 수 없어요';

  @override
  String get viewZipEncrypted => '암호화됨';

  @override
  String get viewAudioBack => '15초 뒤로';

  @override
  String get viewAudioForward => '15초 앞으로';

  @override
  String get viewPlaybackSpeed => '재생 속도';

  @override
  String get viewUiPlotRange => '범위는 [최소, 최대] 형식으로 작성해야 해요';

  @override
  String get viewUiPlotEmpty => '그릴 함수, 점 또는 마커가 없어요';

  @override
  String get viewUiQuizAnswer => 'answer는 0부터 시작하는 인덱스 또는 옵션 텍스트로 옵션을 지정해야 해요';

  @override
  String viewUiSummaryPlot(String value) {
    return '함수 그래프: $value';
  }

  @override
  String viewUiSummaryQuiz(String value) {
    return '퀴즈: $value';
  }

  @override
  String viewUiReplyForm(String value) {
    return '제출: $value';
  }

  @override
  String get viewUiSubmitted => '제출됨';

  @override
  String viewUiSubmittedValue(String value) {
    return '제출됨: $value';
  }

  @override
  String get viewUiSubmitAfterEnd => '답변이 끝나면 제출할 수 있어요';

  @override
  String get viewUiQuizCorrect => '정답이에요';

  @override
  String get viewUiQuizWrong => '다시 생각해 보세요';

  @override
  String viewUiQuizAnswerIs(String value) {
    return '정답: $value';
  }

  @override
  String get viewUiQuizCheck => '정답 확인';

  @override
  String get viewUiQuizRetry => '다시 시도';

  @override
  String get viewUiQuizPickAll => '정답을 모두 선택하세요';

  @override
  String get viewChartArea => '영역 차트';

  @override
  String get viewAppUntitled => '미니 앱';

  @override
  String get viewAppStreaming => '미니 앱 작성 중';

  @override
  String get viewAppWriting => '작성 중';

  @override
  String viewAppLines(int count) {
    return '$count줄';
  }

  @override
  String get viewAppIncomplete => '미니 앱 작성이 끝나지 않았어요';

  @override
  String viewAppTooLarge(int size, int limit) {
    return '미니 앱 크기가 $size KB로 제한($limit KB)을 초과해 실행하지 않았어요';
  }

  @override
  String get viewAppUnsupported => '이 기기에서는 미니 앱을 실행할 수 없어요. 아래에서 소스를 확인하세요.';

  @override
  String get viewAppStarting => '미니 앱 시작 중';

  @override
  String get viewAppTapToRun => '탭하여 실행';

  @override
  String get viewAppInFullscreen => '전체 화면으로 실행 중';

  @override
  String get viewAppFullscreen => '전체 화면';

  @override
  String get viewAppReload => '다시 실행';

  @override
  String get viewAppSource => '소스';

  @override
  String get viewAppClosed => '미니 앱이 중지되었어요';

  @override
  String viewAppErrors(int count) {
    return '오류 $count개';
  }

  @override
  String get viewAppFix => 'AI에게 수정 요청';

  @override
  String viewAppFixMessage(String title, String errors) {
    return '미니 앱 \'$title\' 실행 중 오류가 발생했어요:\n$errors\n수정 후 전체 dsh-app을 다시 보내 주세요.';
  }

  @override
  String viewAppOpenLink(String host) {
    return '브라우저에서 $host 페이지를 열까요?';
  }

  @override
  String get viewAppOk => '확인';

  @override
  String get viewAppLeft => '미니 앱이 현재 페이지를 벗어나려 해 다시 불러왔어요';

  @override
  String get viewChartScatter => '산점도';

  @override
  String get viewChartBubble => '버블 차트';

  @override
  String get viewChartRadar => '레이더 차트';

  @override
  String get viewChartGauge => '게이지';

  @override
  String get viewChartHeatmap => '히트맵';

  @override
  String get viewChartStackedBar => '누적 막대 차트';

  @override
  String get viewChartStackedHorizontalBar => '누적 가로 막대 차트';

  @override
  String get viewChartStackedArea => '누적 영역 차트';

  @override
  String get viewChartCombo => '막대·꺾은선 차트';

  @override
  String viewChartUnitRight(String value) {
    return '오른쪽 축: $value';
  }

  @override
  String viewChartAxisTitle(String label, String unit) {
    return '$label ($unit)';
  }

  @override
  String get viewChartX => 'x';

  @override
  String get viewChartY => 'y';

  @override
  String get viewChartSize => '크기';

  @override
  String viewChartTarget(String value) {
    return '목표 $value';
  }

  @override
  String get viewChartNoData => '데이터 없음';

  @override
  String viewChartPointsSemantics(int count, String xLow, String xHigh, String yLow, String yHigh) {
    return '점 $count개, x 범위 $xLow~$xHigh, y 범위 $yLow~$yHigh';
  }

  @override
  String viewChartTrendSemantics(String value) {
    return '추세 기울기 $value';
  }

  @override
  String viewChartGaugeSemantics(String value, String low, String high) {
    return '$value, 범위 $low~$high';
  }

  @override
  String viewChartHeatSemantics(int rows, int columns, String high, String low) {
    return '$rows행 × $columns열, 최고 $high, 최저 $low';
  }

  @override
  String viewChartSummaryPoints(String kind, int count) {
    return '$kind, 점 $count개';
  }

  @override
  String viewChartSummaryHeat(int rows, int columns, String where, String value) {
    return '히트맵 $rows×$columns, 최고 $where=$value';
  }

  @override
  String viewChartUnknownKind(String value) {
    return '알 수 없는 차트 유형 \'$value\' 대신 막대 차트로 표시해요. 사용 가능: bar, hbar, line, area, donut, scatter, radar, gauge, heatmap, gantt, funnel, waterfall, boxplot, candlestick';
  }

  @override
  String viewChartRadarAxes(int count) {
    return '레이더 차트는 축(categories)이 3–12개 필요해요. 현재 $count개여서 막대 차트로 표시해요';
  }

  @override
  String get viewChartStackedKinds => 'bar, hbar, area 차트만 누적할 수 있어 stacked 설정은 무시했어요';

  @override
  String get viewChartSkippedPoints => '각 점에 x와 y가 있는 점 배열이어야 해서 이 시리즈는 건너뛰었어요';

  @override
  String viewChartBadPoints(int count) {
    return '유효한 유한수 x 또는 y가 없는 점 $count개를 건너뛰었어요';
  }

  @override
  String viewChartPointLimit(int first, int second) {
    return '점 $first개로 상한($second개)을 초과했어요';
  }

  @override
  String viewChartGaugeRange(String low, String high) {
    return 'max는 min보다 커야 해서 $low~$high 범위로 조정했어요';
  }

  @override
  String viewChartBadBands(int count) {
    return 'bands에서 to 또는 tone이 없는 항목 $count개를 무시했어요';
  }

  @override
  String get viewChartExpectedMatrix => '각 행이 숫자 배열인 2차원 배열이어야 해요';

  @override
  String viewChartHeatLimit(int max, int maxRows, int maxColumns, int rows, int columns) {
    return '히트맵은 최대 $maxRows행, $maxColumns열, 총 $max칸까지 지원해 앞 $rows행 $columns열만 표시해요';
  }

  @override
  String viewChartFirstCells(int rows, int columns) {
    return '앞 $rows행 × $columns열만 표시해요';
  }

  @override
  String get viewChartGantt => '간트 차트';

  @override
  String get viewChartFunnel => '퍼널 차트';

  @override
  String get viewChartWaterfall => '폭포수 차트';

  @override
  String get viewChartBoxplot => '박스 플롯';

  @override
  String get viewChartCandlestick => '캔들 차트';

  @override
  String get viewChartToday => '오늘';

  @override
  String get viewChartMilestone => '마일스톤';

  @override
  String get viewChartProgress => '진행률';

  @override
  String viewChartDayCount(int count) {
    return '$count일';
  }

  @override
  String viewChartHoursText(String value) {
    return '$value시간';
  }

  @override
  String viewChartDateRange(String from, String to) {
    return '$from – $to';
  }

  @override
  String viewChartTaskSemantics(String name, String from, String to) {
    return '$name: $from~$to';
  }

  @override
  String viewChartProgressSemantics(String value) {
    return '진행률 $value';
  }

  @override
  String viewChartMilestoneSemantics(String name, String at) {
    return '$name: $at, 마일스톤';
  }

  @override
  String viewChartSummaryGantt(int count, String from, String to) {
    return '간트 차트, 작업 $count개, $from~$to';
  }

  @override
  String get viewChartShareOfFirst => '첫 단계 대비';

  @override
  String get viewChartConversion => '전환율';

  @override
  String viewChartStageSemantics(String label, String value, String rate) {
    return '$label $value, 전환율 $rate';
  }

  @override
  String get viewChartRunningTotal => '누계';

  @override
  String viewChartStepSemantics(String label, String change, String total) {
    return '$label $change, 누계 $total';
  }

  @override
  String viewChartTotalSemantics(String label, String total) {
    return '$label: 합계 $total';
  }

  @override
  String get viewChartMin => '최소';

  @override
  String get viewChartQ1 => '1사분위';

  @override
  String get viewChartMedian => '중앙값';

  @override
  String get viewChartQ3 => '3사분위';

  @override
  String get viewChartMax => '최대';

  @override
  String viewChartOutliers(int count) {
    return '이상치 $count개';
  }

  @override
  String viewChartSampleCount(int count) {
    return '총 $count개';
  }

  @override
  String viewChartBoxSemantics(String label, String min, String q1, String median, String q3, String max) {
    return '$label: 최소 $min, 1사분위 $q1, 중앙값 $median, 3사분위 $q3, 최대 $max';
  }

  @override
  String viewChartMedianOf(String label, String value) {
    return '$label 중앙값 $value';
  }

  @override
  String get viewChartOpen => '시가';

  @override
  String get viewChartHigh => '고가';

  @override
  String get viewChartLow => '저가';

  @override
  String get viewChartClose => '종가';

  @override
  String get viewChartVolume => '거래량';

  @override
  String get viewChartChange => '등락';

  @override
  String viewChartCandleSemantics(
    int count,
    String from,
    String to,
    String high,
    String low,
    String close,
    String change,
  ) {
    return '캔들 $count개, $from~$to: 고가 $high, 저가 $low, 마지막 종가 $close, 등락 $change';
  }

  @override
  String viewChartSummaryCandles(int count, String close, String change) {
    return '캔들 $count개, 마지막 종가 $close ($change)';
  }

  @override
  String get viewChartExpectedTasks => '각 항목에 name, start와 함께 end 또는 days가 포함된 작업 배열이어야 해요';

  @override
  String viewChartBadTasks(int count) {
    return '읽을 수 있는 start 날짜(예: 2026-12-01)가 없는 항목 $count개를 건너뛰었어요';
  }

  @override
  String viewChartTaskSwapped(int count) {
    return 'end가 start보다 이른 항목 $count개의 시작과 종료를 맞바꿨어요';
  }

  @override
  String get viewChartBadDate => '2026-12-01 같은 날짜 형식이어야 해요';

  @override
  String viewChartItemLimit(int count, int limit) {
    return '항목 $count개로 상한($limit개)을 초과했어요';
  }

  @override
  String viewChartFirstItems(int limit) {
    return '앞 $limit개 항목만 표시해요';
  }

  @override
  String get viewChartExpectedStages => '각 항목에 label과 value가 포함된 단계 배열이어야 해요';

  @override
  String viewChartNegativeStages(int count) {
    return '0보다 작은 단계 $count개는 0으로 표시해요';
  }

  @override
  String get viewChartExpectedSteps => '각 항목에 label과 value가 포함된 단계 배열이어야 하며, 합계 항목은 total: true로 표시해요';

  @override
  String get viewChartExpectedBoxes => '각 항목에 values 또는 min, q1, median, q3, max가 포함된 박스 배열이어야 해요';

  @override
  String viewChartBadBoxes(int count) {
    return '숫자를 읽을 수 없는 박스 $count개를 건너뛰었어요';
  }

  @override
  String viewChartBoxOrder(int count) {
    return '다섯 수치가 오름차순이 아닌 박스 $count개를 정렬했어요';
  }

  @override
  String viewChartBoxValueLimit(int limit) {
    return '박스당 최대 $limit개의 값만 읽어요';
  }

  @override
  String get viewChartExpectedCandles => '각 항목에 t, o, h, l, c가 포함된 캔들 배열이어야 해요';

  @override
  String viewChartBadCandles(int count) {
    return '유효한 시가·고가·저가·종가가 없는 캔들 $count개를 건너뛰었어요';
  }

  @override
  String viewChartCandleRange(int count) {
    return '고가/저가가 시가·종가를 감싸지 못한 캔들 $count개의 범위를 넓혔어요';
  }

  @override
  String viewChartLastCandles(int limit) {
    return '최근 $limit개만 표시해요';
  }

  @override
  String get viewChartOutliersName => '이상치';

  @override
  String get viewChartCountName => '개수';

  @override
  String get viewChartQuartiles => '사분위수';

  @override
  String get viewChartWhiskers => '수염 범위';

  @override
  String viewChartLongTasks(int count, int years) {
    return '$years년을 넘는 작업 $count개는 $years년 길이로 표시해요';
  }

  @override
  String get viewFullOpen => '전체 화면으로 보기';

  @override
  String get viewFullReset => '원래대로';

  @override
  String get viewFullPlotHint => '두 손가락으로 확대/축소 · 드래그로 이동 · 두 번 탭해 원래대로';

  @override
  String get viewFullChartHint => '두 손가락으로 확대/축소 · 좌우로 스와이프';

  @override
  String get viewFullChart => '차트';

  @override
  String get viewFullPlot => '함수 그래프';

  @override
  String get viewFullTable => '표';

  @override
  String get viewCardShareImage => '이미지 공유';

  @override
  String get viewCardCopyText => '텍스트 복사';

  @override
  String get viewCardCopyData => '데이터 복사';

  @override
  String viewTimerAlarmText(String length) {
    return '$length 타이머가 끝났어요';
  }

  @override
  String viewTimerAlarmHours(int count) {
    return '$count시간';
  }

  @override
  String viewTimerAlarmMinutes(int count) {
    return '$count분';
  }

  @override
  String viewTimerAlarmSeconds(int count) {
    return '$count초';
  }

  @override
  String get viewTimerAlarmChannel => '타이머';

  @override
  String get viewTimerAlarmOff => '알림이 꺼져 있어 DSH Go가 백그라운드에 있을 때 타이머 종료 알림을 받을 수 없어요';

  @override
  String get viewTimerAlarmSettings => '알림 켜기';

  @override
  String get viewUiTimerStart => '시작';

  @override
  String get viewUiTimerPause => '일시정지';

  @override
  String get viewUiTimerResume => '계속';

  @override
  String get viewUiTimerReset => '초기화';

  @override
  String get viewUiTimerPaused => '일시정지됨';

  @override
  String get viewUiTimerDone => '시간 종료';

  @override
  String viewUiTimerDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '일');
    return '$_temp0';
  }

  @override
  String get viewUiTimerLeftTitle => '카운트다운';

  @override
  String get viewUiTimerSinceTitle => '경과 시간';

  @override
  String viewUiTimerLeft(int days, String rest) {
    return '$days일 $rest 남음';
  }

  @override
  String viewUiTimerSince(int days, String rest) {
    return '$days일 $rest 경과';
  }

  @override
  String get viewUiTimerUntil => '카운트다운에는 인식할 수 있는 시간이 필요해요 (예: 2026-12-31T00:00:00+08:00)';

  @override
  String get viewUiTimerSeconds => '타이머 시간은 1초에서 1일 사이여야 해요';

  @override
  String viewUiSummaryTimer(String value) {
    return '타이머: $value';
  }

  @override
  String viewUiChecklistFirst(int limit) {
    return '앞 $limit개 항목만 표시해요';
  }

  @override
  String viewUiChecklistProgress(int done, int total) {
    return '$done/$total';
  }

  @override
  String get viewUiChecklistAllDone => '모두 완료';

  @override
  String get viewUiChecklistClear => '체크 해제';

  @override
  String viewUiSummaryChecklist(String value) {
    return '체크리스트: $value';
  }

  @override
  String viewUiSummaryApp(String value) {
    return '[미니 앱] $value';
  }

  @override
  String get visitCalendarTitle => '함께한 날들';

  @override
  String get visitStreakLabel => '연속 방문';

  @override
  String visitDaysUnit(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '일');
    return '$_temp0';
  }

  @override
  String get visitThisMonth => '이번 달';

  @override
  String get visitInAll => '누적';

  @override
  String get visitMonthPrevious => '이전 달';

  @override
  String get visitMonthNext => '다음 달';

  @override
  String visitDayCame(String date) {
    return '$date, 방문함';
  }

  @override
  String get visitMilestoneFirst => '첫 번째 물방울이에요. 바닷가에 오신 걸 환영해요';

  @override
  String get visitMilestone3 => '3일 연속 방문, 고래가 당신을 기억했어요';

  @override
  String get visitMilestone7 => '꼬박 일주일, 바닷가에 반가운 얼굴이 생겼어요';

  @override
  String get visitMilestone14 => '2주 연속, 파도도 이제 당신을 알아봐요';

  @override
  String get visitMilestone30 => '30일 연속, 한 달 치 물방울이 가득 찼어요';

  @override
  String get visitMilestone100 => '100일째, 이 바다에도 당신의 자리가 생겼어요';

  @override
  String get visitMilestone365 => '꼬박 일 년, 매일 찾아와 주어 고마워요';

  @override
  String visitTopLine(int count) {
    return '$count일 방문';
  }

  @override
  String visitStarsLine(int stars) {
    final intl.NumberFormat starsNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String starsString = starsNumberFormat.format(stars);

    return 'GitHub에서 $starsString명이 Star를 눌렀어요';
  }

  @override
  String get talkHeatPastYear => '지난 1년간의 대화';

  @override
  String talkHeatTurnsUnit(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '턴');
    return '$_temp0';
  }

  @override
  String get talkHeatLess => '적음';

  @override
  String get talkHeatMore => '많음';

  @override
  String talkHeatBest(int count) {
    return '하루 최다 $count턴 대화';
  }

  @override
  String get talkHeatEmpty => '대화를 한 번 나누면 오늘 칸에 불이 켜져요';

  @override
  String get talkHeatFilling => '이전 대화를 불러오는 중…';

  @override
  String get voiceSettingsTitle => '음성';

  @override
  String get voiceModeAuto => '자동';

  @override
  String get voiceModeSystem => '시스템';

  @override
  String get voiceModeEngine => '음성 모델';

  @override
  String get voiceModeAutoHint => 'DeepSeek 계정이나 API 키가 있으면 DeepSeek을 사용하고, 없으면 음성 모델이나 시스템 인식을 사용해요';

  @override
  String get voiceModeSystemHint => '기기 설정에 선택된 음성 인식 서비스를 사용해요';

  @override
  String get voiceModeEngineHint => '엔진에 내장된 음성 모델로 인식해요';

  @override
  String get voiceRemoteHint => '녹음을 현재 원격 호스트로 보내 호스트의 모델이나 클라우드 서비스로 인식해요';

  @override
  String get voiceRemoteNotReady => '원격 호스트의 음성 인식이 아직 준비되지 않았어요. 음성 설정을 확인하거나 다른 인식 방식을 선택해 주세요';

  @override
  String get voiceRemoteUnavailable => '이 호스트는 음성 인식을 지원하지 않거나 아직 활성화되지 않았어요';

  @override
  String get voiceRemoteFooter => '호스트에서 모델을 다운로드하거나 기본 인식 서비스를 변경해도 위 인식 방식은 바뀌지 않아요.';

  @override
  String get voiceRemoteCloud => '클라우드 서비스';

  @override
  String get voiceRemoteUse => '기본으로 설정';

  @override
  String get voiceFallbackStarted => '음성 모델로 전환했어요. 다시 말씀해 주세요';

  @override
  String get voiceChooseSystem => '시스템 설정에서 음성 인식 서비스를 선택해 주세요';

  @override
  String get voiceConfigureEngine => '먼저 음성 설정에서 음성 모델을 다운로드해 주세요';

  @override
  String get voiceConfigureEither => '시스템 인식을 사용할 수 없어요. 음성 설정에서 음성 모델을 다운로드할 수 있어요';

  @override
  String get voiceErrorNetworkTimeout => '음성 인식 연결 시간이 초과되었어요. 네트워크를 확인해 주세요';

  @override
  String get voiceErrorNetwork => '음성 인식 네트워크 연결에 실패했어요';

  @override
  String get voiceErrorAudio => '음성 녹음에 실패했어요. 마이크를 확인해 주세요';

  @override
  String get voiceErrorServer => '시스템 인식 서비스에 오류가 발생했어요. 잠시 후 다시 시도해 주세요';

  @override
  String get voiceErrorClient => '시스템 인식을 시작할 수 없어요. 음성 서비스를 확인해 주세요';

  @override
  String get voiceErrorSpeechTimeout => '목소리가 감지되지 않았어요. 다시 말씀해 주세요';

  @override
  String get voiceErrorNoMatch => '잘 못 들었어요. 다시 말씀해 주세요';

  @override
  String get voiceErrorBusy => '시스템 인식이 사용 중이에요. 잠시 후 다시 시도해 주세요';

  @override
  String get voiceErrorPermission => '음성 입력을 사용하려면 마이크 권한이 필요해요';

  @override
  String get voiceErrorTooManyRequests => '음성 인식 요청이 너무 많아요. 잠시 후 다시 시도해 주세요';

  @override
  String get voiceErrorDisconnected => '시스템 인식 서비스 연결이 끊어졌어요';

  @override
  String get voiceErrorLanguageUnsupported => '시스템 인식에서 이 언어를 지원하지 않아요';

  @override
  String get voiceErrorLanguageUnavailable => '먼저 음성 서비스에서 이 언어를 다운로드해 주세요';

  @override
  String get voiceErrorSupportCheck => '음성 서비스가 인식 지원 여부 확인을 지원하지 않아요';

  @override
  String get voiceErrorDownloadEvents => '음성 서비스가 모델 다운로드 진행률 조회를 지원하지 않아요';

  @override
  String voiceErrorUnknown(int code) {
    return '음성 서비스 오류: $code. 다른 인식 서비스를 선택해 주세요';
  }

  @override
  String get voiceSettingsFailed => '음성 설정을 불러오지 못했어요. 다시 시도해 주세요';

  @override
  String get voiceModeSection => '인식 방식';

  @override
  String get voiceModelSection => '음성 모델';

  @override
  String get voiceModelFooter => '다운로드하면 한국어, 중국어, 영어, 광둥어, 일본어를 기기에서 직접 인식하며 녹음이 외부로 나가지 않아요.';

  @override
  String get voiceModelWaiting => '엔진이 시작되면 다운로드할 수 있어요';

  @override
  String get voiceModelUnsupported => '현재 엔진은 음성 모델을 지원하지 않아요';

  @override
  String get voiceModelAbsent => '미다운로드';

  @override
  String get voiceModelDownloading => '다운로드 중';

  @override
  String get voiceModelPreparing => '검증 및 불러오는 중';

  @override
  String get voiceModelReady => '준비됨';

  @override
  String get voiceModelFailed => '다운로드 실패';

  @override
  String voiceModelBytes(String done, String total) {
    return '$done / $total';
  }

  @override
  String voiceModelReadyNote(String size) {
    return '$size 사용 중, 오프라인에서도 사용할 수 있어요';
  }

  @override
  String voiceModelAbsentNote(String size) {
    return '다운로드 약 $size';
  }

  @override
  String get voiceModelWaitingNote => '엔진이 시작되면 다운로드가 시작돼요';

  @override
  String get voiceModelFailNetwork => '네트워크 연결에 실패했어요';

  @override
  String get voiceModelFailTimeout => '다운로드가 오랫동안 진행되지 않았어요';

  @override
  String get voiceModelFailCertificate => '보안 연결에 실패했어요. 기기 날짜와 시간을 확인해 주세요';

  @override
  String get voiceModelFailServer => '다운로드 서버를 일시적으로 사용할 수 없어요';

  @override
  String get voiceModelFailIntegrity => '파일 무결성 검증을 통과하지 못했어요';

  @override
  String voiceModelFailStorage(String size) {
    return '저장 공간이 부족해요(약 $size 추가 필요)';
  }

  @override
  String get voiceModelFailEngine => '엔진이 응답하지 않아요';

  @override
  String get voiceModelFailUnknown => '다운로드가 완료되지 않았어요';

  @override
  String get voiceModelDownload => '다운로드';

  @override
  String get voiceModelResume => '이어서 다운로드';

  @override
  String get voiceModelRedownload => '다시 다운로드';

  @override
  String get voiceModelMeteredTitle => '모바일 데이터로 다운로드할까요?';

  @override
  String voiceModelMeteredBody(String size) {
    return '음성 모델 크기: 약 $size. 모바일 데이터가 사용돼요.';
  }

  @override
  String get voiceModelDeleteTitle => '음성 모델을 삭제할까요?';

  @override
  String get voiceModelDeleteBody => '삭제하면 음성 입력은 시스템 인식으로 전환되며, 필요할 때 언제든 다시 다운로드할 수 있어요.';

  @override
  String get voiceModelDeleteFailed => '음성 모델을 삭제하지 못했어요. 다시 시도해 주세요';

  @override
  String get voiceModelDeleteStopping => '다운로드 중지 처리 중이에요. 잠시 후 삭제해 주세요';

  @override
  String voiceModelStartedToast(String size) {
    return '음성 모델 다운로드 시작 · 약 $size';
  }

  @override
  String voiceModelResumedToast(String size) {
    return '음성 모델 이어서 다운로드 · 남은 용량 약 $size';
  }

  @override
  String get voiceModelReadyToast => '음성 입력 준비 완료';

  @override
  String voiceModelFailedToast(String reason) {
    return '음성 모델 다운로드 실패: $reason';
  }

  @override
  String voiceModelNoticeDownloading(int percent) {
    return '음성 모델 다운로드 중 $percent%';
  }

  @override
  String get voiceModelNoticePreparing => '음성 모델 검증 중';

  @override
  String get voiceModelNoticeFailed => '음성 모델 다운로드 실패, 앱을 열어 다시 시도해 주세요';

  @override
  String get voiceModeDeepseek => 'DeepSeek';

  @override
  String get voiceModeDeepseekHint => 'DeepSeek 음성 인식을 사용하며 로그인한 계정 또는 API 키로 결제돼요';

  @override
  String get voiceModeCloud => '기타 클라우드 서비스';

  @override
  String get voiceModeCloudHint => 'OpenAI 호환 음성 전사 API(예: Whisper, SiliconFlow)';

  @override
  String get voiceModeOffline => '내장 모델';

  @override
  String get voiceModeOfflineHint => 'SenseVoice는 앱 안에서 실행되며 엔진이나 시스템 인식기를 사용하지 않습니다. 이 기기에서도 원격 호스트에서도 작동합니다';

  @override
  String get voiceCloudSection => '클라우드 인식 서비스';

  @override
  String get voiceCloudFooter => '녹음이 인식을 위해 이 서비스로 전송돼요. 키는 이 기기에만 저장돼요.';

  @override
  String get voiceCloudBaseHelper => '/v1까지만 입력하세요. 앱이 …/audio/transcriptions를 요청해요';

  @override
  String get voiceCloudModelHelper => '예: whisper-1, FunAudioLLM/SenseVoiceSmall';

  @override
  String get voiceScribeReadFailed => '음성 설정을 불러오지 못했어요. 다시 시도해 주세요.';

  @override
  String get voiceScribeSavedReadFailed => '저장했어요. 새로고침하면 최신 설정을 볼 수 있어요.';

  @override
  String get voiceScribeSaveUnconfirmed => '저장 여부를 확인하지 못했어요. 새로고침하거나 다시 시도해 주세요.';

  @override
  String get voiceScribeTitle => '음성 설정';

  @override
  String get voiceScribePolishPrompt => '다듬기 프롬프트';

  @override
  String get voiceScribeLanguage => '인식 언어';

  @override
  String get voiceScribeRefresh => '새로고침';

  @override
  String get voiceScribeHostChanged => '연결이 변경되었어요. 다시 열어주세요.';

  @override
  String get voiceScribeUnsupported => '현재 연결에서는 음성 설정을 지원하지 않아요.';

  @override
  String get voiceScribePluginDefault => '기본값';

  @override
  String get voiceScribeBuiltInPrompt => '기본 내장 프롬프트';

  @override
  String get voiceScribeProviders => '인식 서비스';

  @override
  String get voiceScribeKeySet => '키 설정됨';

  @override
  String get voiceScribeNoKey => '키 미설정';

  @override
  String get voiceScribeHotwords => '핫워드';

  @override
  String voiceScribeHotwordRules(int count) {
    return '규칙 $count개';
  }

  @override
  String get wallpaperTitle => '배경화면';

  @override
  String get wallpaperDefault => '기본값';

  @override
  String get wallpaperCustom => '사용자 지정';

  @override
  String get wallpaperFrame => '위치 조정';

  @override
  String get wallpaperBlur => '블러';

  @override
  String get wallpaperLighten => '밝게';

  @override
  String get wallpaperDim => '어둡게';

  @override
  String get wallpaperGuard => '텍스트 가독성 자동 유지';

  @override
  String get wallpaperGuardHint => '끄면 위 슬라이더 값만 그대로 적용되며 0에서는 원본 이미지가 표시돼요';

  @override
  String get wallpaperGuardMotionHint => '움직이는 이미지 재생 중에는 글자 색상만 조절하고 화면 위에 가림막을 씌우지 않아요';

  @override
  String get wallpaperPlay => '움직이는 이미지 재생';

  @override
  String get wallpaperPlayHint => '동작 줄이기 설정 시 첫 프레임만 표시해요';

  @override
  String get wallpaperPlayVideo => '동영상 재생';

  @override
  String get wallpaperPlayVideoHint => '동작 줄이기 또는 경량 모드에서는 첫 프레임만 표시해요';

  @override
  String get wallpaperVolume => '동영상 소리';

  @override
  String get wallpaperReplaceMedia => '이미지 또는 동영상 변경';

  @override
  String get wallpaperReplace => '이미지 변경';

  @override
  String get wallpaperPreview => '미리보기';

  @override
  String get wallpaperPreviewPaused => '미리보기 · 동적 재생 일시 정지됨';

  @override
  String get wallpaperPreviewReducedMotion => '미리보기 · 동작 줄이기로 첫 프레임만 표시';

  @override
  String get wallpaperPreviewLightweight => '미리보기 · 경량 모드로 첫 프레임만 표시';

  @override
  String get wallpaperFooter => '홈, 채팅, 사이드바에 적용돼요. 밝게는 라이트 모드에서, 어둡게는 다크 모드에서 각각 적용돼요. PNG, JPEG, WebP, GIF(15 MB 이하)';

  @override
  String get wallpaperFooterMedia =>
      '홈, 채팅, 사이드바에 적용돼요. 밝게는 라이트 모드에서, 어둡게는 다크 모드에서 각각 적용돼요. 이미지(PNG, JPEG, WebP, GIF) 15 MB 이하, MP4 동영상 30 MB 이하이며 동영상은 소리 꺼짐 상태로 반복 재생돼요';

  @override
  String get wallpaperChanged => '배경화면을 변경했어요';

  @override
  String get wallpaperTooLarge => '이미지가 15 MB를 초과해요';

  @override
  String get wallpaperOverLimit => '파일이 30 MB를 초과해요';

  @override
  String get wallpaperUnsupported => 'PNG, JPEG, WebP, GIF 형식만 지원해요';

  @override
  String get wallpaperUnsupportedMedia => 'PNG, JPEG, WebP, GIF, MP4 형식만 지원해요';

  @override
  String get wallpaperUnreadable => '이 이미지를 읽을 수 없어요';

  @override
  String get wallpaperUnavailable => '앨범을 열 수 없어요';

  @override
  String get wallpaperBroken => '읽을 수 없음';

  @override
  String get wallpaperEditorHint => '드래그하거나 두 손가락으로 확대/축소';

  @override
  String get wallpaperEditorReset => '초기화';

  @override
  String get wallpaperSampleTitle => '주말에 바닷가 가기';

  @override
  String get wallpaperSampleStatus => '방금 전';

  @override
  String get wallpaperSampleQuestion => '이번 주 토요일에 바닷가 가기 좋을까요?';

  @override
  String get wallpaperSampleAnswer => '좋아요. 토요일 오후는 맑고 바람도 잔잔하며 파도도 0.5m 미만이라 이번 주 중 가장 좋은 날이에요.';

  @override
  String get wallpaperSampleNote => '해 질 녘에는 기온이 꽤 내려가니 얇은 겉옷을 챙기세요.';

  @override
  String get wallpaperSampleTool => '날씨 출처 3곳 확인함';

  @override
  String get searchKwWallpaper => '배경,배경화면,채팅 배경,사용자 지정 배경,배경 변경,블러,배경 이미지,움짤,동적 배경,GIF,동영상 배경,MP4,배경 소리,wallpaper';

  @override
  String get webTitle => 'DSH Web';

  @override
  String get webSshAppOnly => 'SSH 터널 주소는 앱 안에서만 열 수 있어요';

  @override
  String get webRelayUnavailable => 'DSH Remote 릴레이로 연결 중에는 DSH Web을 열 수 없어요. 해당 컴퓨터에서 직접 열어 주세요';

  @override
  String get webSshHost => 'SSH 호스트';

  @override
  String get webLocalAppOnly => '로컬 주소에는 시작 토큰이 포함되어 앱 안에서만 열 수 있어요';

  @override
  String get webEngineStatus => '엔진 상태';

  @override
  String get webEngineStarting => '엔진 시작 중';

  @override
  String get webEngineStartFailed => '엔진을 시작하지 못했어요';

  @override
  String get webEngineNotRunning => '엔진이 실행 중이 아니에요';

  @override
  String get webEngineProblem => '엔진에 문제가 발생했어요';

  @override
  String get webStartingSoon => '잠시만 기다려 주세요. DSH Web이 곧 준비돼요';

  @override
  String get webStartToOpen => 'DSH Web은 로컬 엔진으로 실행돼요. 엔진을 시작하면 열 수 있어요';

  @override
  String get webRestart => '다시 시작';

  @override
  String get webStartEngine => '엔진 시작';

  @override
  String get webSwitchToWeb => '웹 인터페이스로 전환';

  @override
  String get webNativeFeatures => '네이티브 기능';

  @override
  String get webSwitchToNative => '네이티브 인터페이스로 전환';

  @override
  String get webAppSettings => '앱 설정';

  @override
  String get webSwitchHost => '호스트 전환';

  @override
  String get webAttachmentTooLarge => '첨부 파일이 너무 커서 DSH Web으로 넘기지 못했어요';

  @override
  String get webTextCopied => '텍스트를 복사했어요. 입력창에 붙여넣어 주세요';

  @override
  String get webAttachmentFailed => '첨부 파일을 DSH Web으로 넘기지 못했어요';

  @override
  String get webHostUnavailable => '이 호스트에서는 DSH Web을 열 수 없어요';

  @override
  String get webChatGone => '이 채팅은 더 이상 존재하지 않아요';

  @override
  String get webPageClosed => '페이지가 닫혔어요';

  @override
  String get webChatsWorkspaces => '채팅 및 워크스페이스';

  @override
  String get webRefresh => '새로고침';

  @override
  String get webOpenInBrowser => '브라우저에서 열기';

  @override
  String get webBrowserUnavailable => '브라우저에서 열 수 없어요';

  @override
  String get webReopen => '다시 열기';

  @override
  String get webPageNotOpened => '페이지를 열지 못했어요';

  @override
  String get webCheckConnection => '네트워크나 엔진 상태를 확인한 뒤 다시 시도해 주세요';

  @override
  String get webTargetSessionMissing => 'DSH Web에서 이 채팅을 찾지 못해 홈 화면에 머물렀어요';

  @override
  String get webTargetNotLoaded => 'DSH Web 로딩이 아직 끝나지 않았어요';

  @override
  String get webTargetSettingsMissing => '이 설정 페이지를 찾지 못했어요. 먼저 로그인하거나 해당 플러그인을 켜야 할 수 있어요';

  @override
  String get webTargetPluginMissing => '이 플러그인을 찾지 못했어요. 현재 프로필에 없을 수 있어요';

  @override
  String get webTargetSidebarFailed => '사이드바를 열지 못했어요. 먼저 DSH Web에서 이 채팅을 연 뒤 다시 시도해 주세요';

  @override
  String get webTargetCordisMissing => 'Cordis 패널을 찾지 못했어요. 플러그인이 제거되었을 수 있어요';

  @override
  String get webTargetNewChatFailed => '새 채팅을 만들지 못해 DSH Web 홈 화면에 머물렀어요';

  @override
  String get webTargetPageFailed => '이 페이지를 바로 열지 못해 DSH Web 홈 화면에 머물렀어요';

  @override
  String webConnectHostFirst(String name) {
    return '아직 \'$name\'에 연결되지 않았어요. 연결한 뒤 DSH Web을 열어 주세요';
  }

  @override
  String get webTargetTabMissing => '이 탭을 찾지 못했어요. 관련 플러그인이 꺼져 있을 수 있어요';

  @override
  String get workshopTitle => '워크숍';

  @override
  String get workshopSubtitle => '다른 사람들이 만든 테마, 펫, 컴패니언 중 마음에 드는 것을 설치해 보세요';

  @override
  String get workshopEntrySubtitle => '다른 사람들이 만든 펫과 컴패니언 찾아보기';

  @override
  String get workshopTabBrowse => '둘러보기';

  @override
  String get workshopTabMine => '내 업로드';

  @override
  String get workshopKindAll => '전체';

  @override
  String get workshopKindPet => '픽셀 펫';

  @override
  String get workshopKindCompanion => '컴패니언';

  @override
  String get workshopKindTheme => '테마';

  @override
  String get workshopSearchHint => '작품, 제작자 또는 태그 검색';

  @override
  String get workshopCategoryAll => '전체 카테고리';

  @override
  String get workshopCategoryAi => 'AI';

  @override
  String get workshopCategoryGame => '게임';

  @override
  String get workshopCategoryAnimal => '동물';

  @override
  String get workshopCategoryAnime => '애니메이션';

  @override
  String get workshopCategoryDsh => 'DSH';

  @override
  String get workshopCategoryFandom => '팬덤';

  @override
  String get workshopCategoryMinimal => '미니멀';

  @override
  String get workshopCategoryGlass => '글래스';

  @override
  String get workshopCategoryRetro => '레트로';

  @override
  String get workshopCategoryOriginal => '오리지널';

  @override
  String get workshopCategoryOther => '기타';

  @override
  String get workshopResetFilters => '필터 초기화';

  @override
  String get workshopGet => '받기';

  @override
  String get workshopRefresh => '새로고침';

  @override
  String workshopByAuthor(String author) {
    return '$author 제작';
  }

  @override
  String get workshopEmptyTitle => '아직 비어 있어요';

  @override
  String get workshopEmptyMessage => '아직 등록된 작품이 없어요. 첫 번째 작품을 공유해 보세요.';

  @override
  String get workshopNoMatchTitle => '검색 결과가 없어요';

  @override
  String get workshopNoMatchMessage => '다른 키워드로 검색하거나 필터를 초기화해 보세요.';

  @override
  String get workshopUnavailableTitle => '지금은 워크숍을 열 수 없어요';

  @override
  String get workshopNotOpenTitle => '워크숍이 아직 열리지 않았어요';

  @override
  String get workshopNotOpenMessage => '이 버전에는 아직 워크숍 서비스가 연결되어 있지 않아요.';

  @override
  String workshopShowingOlder(String when) {
    return '새로고침하지 못해 이전에 저장된 목록($when)을 보여드려요.';
  }

  @override
  String get workshopLocalUnknown => '이 기기에 설치된 항목을 읽지 못해 \'설치됨\' 상태가 정확하지 않을 수 있어요.';

  @override
  String get workshopStatVersion => '버전';

  @override
  String get workshopStatSize => '크기';

  @override
  String get workshopStatLicense => '라이선스';

  @override
  String get workshopStatUpdated => '업데이트';

  @override
  String get workshopAbout => '소개';

  @override
  String get workshopNoDescription => '제작자가 소개를 작성하지 않았어요.';

  @override
  String get workshopSource => '출처';

  @override
  String workshopMinApp(String version) {
    return 'DSH Go $version 이상 버전이 필요해요.';
  }

  @override
  String workshopInstalledVersion(String version) {
    return '$version 설치됨';
  }

  @override
  String workshopUpdateTo(String version) {
    return '$version 버전으로 업데이트';
  }

  @override
  String get workshopInstalledWithdrawn => '설치된 버전이 철회됐어요. 계속 사용할 수는 있지만, 새 버전이 있으면 업데이트하고 없다면 제거하는 것을 권장해요.';

  @override
  String get workshopPhasePreparing => '준비 중…';

  @override
  String get workshopPhaseDownloading => '다운로드 중';

  @override
  String get workshopPhaseVerifying => '검증 중…';

  @override
  String get workshopPhaseCancelling => '취소 중…';

  @override
  String workshopProgressBytes(String received, String total) {
    return '$received / $total';
  }

  @override
  String get workshopInstallDone => '설치 완료';

  @override
  String get workshopInstallDonePet => '설치했어요! \'펫\' 페이지에서 적용할 수 있어요.';

  @override
  String get workshopInstallDoneCompanion => '설치했어요! \'컴패니언 하우스\'에서 만나 보세요.';

  @override
  String get workshopInstallDoneTheme => '설치했어요! \'외관\' 페이지에서 적용할 수 있어요.';

  @override
  String get workshopThemePreviewAction => '미리보기';

  @override
  String get workshopThemePreviewTitle => '테마 미리보기';

  @override
  String get workshopThemePreviewLoading => '미리보기 준비 중…';

  @override
  String get workshopThemePreviewTabChat => '채팅';

  @override
  String get workshopThemePreviewTabNew => '새 채팅';

  @override
  String get workshopThemePreviewLight => '라이트';

  @override
  String get workshopThemePreviewDark => '다크';

  @override
  String get workshopThemePreviewApplyApp => '앱 전체에서 미리 보기';

  @override
  String get workshopThemePreviewApplyHint => '메모리에서만 임시 적용되며 저장되지 않아요. 미리보기를 닫으면 원래 테마로 돌아와요.';

  @override
  String get workshopThemePreviewStop => '미리보기 종료';

  @override
  String get workshopThemePreviewInstall => '바로 설치';

  @override
  String get workshopThemePreviewActiveBanner => '앱 전체 미리보기 중이에요. 닫으면 원래대로 돌아와요';

  @override
  String get workshopInstallDoneRefreshIssue => '설치는 완료됐지만 목록을 새로고침하지 못했어요. 페이지를 다시 열면 보여요.';

  @override
  String get workshopInstallCancelled => '취소했어요. 기기 내 파일은 변경되지 않았어요.';

  @override
  String get workshopInstallBusy => '이전 설치 또는 제거 작업이 아직 진행 중이에요. 끝난 뒤 다시 시도해 주세요.';

  @override
  String get workshopReplaceTitle => '기존 항목을 덮어쓸까요?';

  @override
  String workshopReplaceMessage(String title) {
    return '이 워크숍 항목 외의 경로로 설치된 같은 이름의 리소스가 이미 있어요.\n\n계속하면 \'$title\' 항목으로 덮어쓰며, 되돌릴 수 없어요.';
  }

  @override
  String get workshopReplaceConfirm => '덮어쓰기';

  @override
  String get workshopReport => '신고';

  @override
  String get workshopErrorNetwork => '네트워크에 연결할 수 없어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get workshopErrorTimeout => '요청 시간이 초과됐어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get workshopErrorServer => '워크숍 서비스에 일시적인 오류가 발생했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get workshopErrorRateLimited => '요청이 너무 잦아요. 잠시 후 다시 시도해 주세요.';

  @override
  String get workshopErrorBadData => '워크숍에서 잘못된 데이터를 받아 무시했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get workshopErrorCatalogChanged => '이 작품의 정보가 방금 변경됐어요. 새로고침 후 다시 확인해 주세요.';

  @override
  String get workshopErrorNotFound => '이 작품을 찾을 수 없어요. 내려갔을 수 있어요.';

  @override
  String get workshopErrorWithdrawn => '이 버전은 철회되어 설치할 수 없어요.';

  @override
  String get workshopErrorMinApp => '설치하려면 먼저 앱을 업데이트해 주세요.';

  @override
  String get workshopErrorUnsupported => '현재 앱 버전에서는 이 유형의 작품을 지원하지 않아요.';

  @override
  String get workshopErrorCompanionOff => '컴패니언 작품은 현재 일시 중지된 상태예요.';

  @override
  String get workshopErrorUploadOff => '현재 워크숍에서 작품 제출을 받지 않고 있어요.';

  @override
  String get workshopErrorNoSpace => '기기 저장 공간이 부족해요. 공간을 확보한 뒤 다시 시도해 주세요.';

  @override
  String get workshopErrorStorage => '기기의 파일을 읽거나 쓰지 못했어요.';

  @override
  String get workshopErrorIntegrity => '파일 검증에 실패해 다운로드한 파일을 삭제했어요. 다시 시도해 주세요.';

  @override
  String get workshopErrorDowngrade => '더 최신 버전이 이미 설치되어 있어 다운그레이드할 수 없어요.';

  @override
  String get workshopErrorRuntimeMissing => '다른 컴패니언을 설치하기 전에 먼저 \'컴패니언 하우스\'에서 캐릭터를 초대해 주세요.';

  @override
  String get workshopErrorReadersBusy => '컴패니언이 사용 중이에요. \'컴패니언 하우스\'를 나가거나 플로팅 창을 닫은 뒤 다시 시도해 주세요.';

  @override
  String get workshopErrorInstallRecord => '기기 내 설치 기록이 일치하지 않아 변경하지 않았어요.';

  @override
  String get workshopErrorOtherOrigin => '다른 워크숍에서 설치한 항목이에요.';

  @override
  String get workshopErrorSignIn => '먼저 GitHub 계정으로 로그인해 주세요.';

  @override
  String get workshopErrorConsent => '먼저 워크숍이 로그인 신원을 확인하도록 동의해 주세요.';

  @override
  String get workshopErrorAccountMismatch => '현재 로그인한 계정 유형이 이 워크숍과 맞지 않아요. 다시 로그인해 주세요.';

  @override
  String get workshopErrorAccountDown => '지금은 GitHub로 신원을 확인할 수 없어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get workshopErrorPreferences => '이 기기에 기록을 저장하지 못해 진행을 멈췄어요.';

  @override
  String get workshopErrorBusy => '이전 작업이 아직 끝나지 않았어요. 잠시만 기다려 주세요.';

  @override
  String get workshopErrorCancelled => '취소했어요.';

  @override
  String get workshopErrorUnknownResult => '처리되었는지 확실하지 않아요. 다시 시도하기 전에 새로고침해서 확인해 주세요.';

  @override
  String get workshopErrorGeneric => '작업에 실패했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String workshopErrorWithCode(String code) {
    return '작업에 실패했어요. 잠시 후 다시 시도해 주세요. ($code)';
  }

  @override
  String workshopErrorPackage(String code) {
    return '패키지에 규격에 맞지 않는 파일이 있어 업로드할 수 없어요 ($code).';
  }

  @override
  String get workshopDisclosureTitle => '워크숍에서 GitHub 신원 확인 허용';

  @override
  String get workshopDisclosureLead =>
      '작품 제출, 업로드 관리 또는 신고를 위해 본인 확인이 필요해요. GitHub 로그인 자격 증명이 아래 워크숍 서비스로 전송되어 GitHub에 계정을 확인해요.';

  @override
  String get workshopDisclosureWorker => '자격 증명을 받는 워크숍';

  @override
  String get workshopDisclosureAccount => '신원을 확인하는 계정 서비스';

  @override
  String get workshopDisclosureUse => '작품 제출, 업로드 관리 및 신고 시에만 함께 전송되며, GitHub 신원 확인 용도로만 사용하고 저장하지 않아요.';

  @override
  String get workshopDisclosureKept => '자격 증명은 이 기기에만 저장되며 위 두 주소에 대한 동의 내역도 함께 기록돼요. 주소가 바뀌면 다시 확인을 요청해요.';

  @override
  String get workshopDisclosureStale => '주소가 방금 변경됐어요. 현재 표시된 주소를 다시 확인해 주세요.';

  @override
  String get workshopDisclosureAccept => '동의하고 계속';

  @override
  String get workshopDisclosureDecline => '나중에';

  @override
  String get workshopDisclosureUnsaved => '이번 동의는 적용됐지만 기기에 저장하지 못했어요. 다음에 다시 물어볼 수 있어요.';

  @override
  String get workshopSignInTitle => 'GitHub로 로그인';

  @override
  String get workshopSignInLead => '워크숍은 GitHub로 제작자를 식별해요. 이번 권한 요청은 공개 프로필(사용자 이름과 계정 ID)만 읽으며 저장소에는 접근하지 않아요.';

  @override
  String get workshopSignInPreparing => 'GitHub에서 인증 코드를 받아오는 중…';

  @override
  String get workshopSignInSteps => 'GitHub 인증 페이지에 코드를 입력하고 권한을 승인한 뒤 여기로 돌아오세요.';

  @override
  String get workshopSignInOpen => '복사하고 GitHub 열기';

  @override
  String get workshopSignInCopied => '인증 코드를 복사했어요';

  @override
  String get workshopSignInWaiting => 'GitHub 승인을 기다리는 중…';

  @override
  String get workshopSignInExpired => '인증 코드가 만료됐어요.';

  @override
  String get workshopSignInDenied => 'GitHub에서 권한 승인을 취소했어요.';

  @override
  String get workshopSignInNetwork => 'GitHub에 연결할 수 없어요. 네트워크를 확인한 뒤 다시 시도해 주세요.';

  @override
  String get workshopSignInUnconfigured => '이 워크숍은 아직 GitHub 로그인을 지원하지 않아요.';

  @override
  String get workshopSignInAgain => '인증 코드 다시 받기';

  @override
  String workshopAccountLine(String login) {
    return 'GitHub 계정 $login';
  }

  @override
  String get workshopAccountSignOut => '로그아웃';

  @override
  String get workshopAccountSignedOut => '로그아웃했어요. 권한을 완전히 해제하려면 GitHub 설정의 \'Applications\'에서 제거해 주세요.';

  @override
  String get workshopAccountSignOutFailed => '로그아웃하지 못했어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get workshopInstalledEmptyTitle => '아직 워크숍에서 설치한 항목이 없어요';

  @override
  String get workshopInstalledEmptyMessage => '\'둘러보기\'에서 설치한 펫과 컴패니언이 여기에 표시돼요.';

  @override
  String get workshopInstalledEmptyAction => '둘러보기';

  @override
  String get workshopInstalledLoadFailedTitle => '설치된 항목을 불러오지 못했어요';

  @override
  String get workshopInstalledLoadStale => '다시 불러오지 못해 이전 결과를 표시하고 있어요.';

  @override
  String get workshopInstalledCatalogStale => '업데이트 및 철회 정보가 최신이 아닐 수 있어요.';

  @override
  String get workshopInstalledCatalogUnknown => '지금은 업데이트 및 철회 정보를 확인할 수 없어요.';

  @override
  String get workshopInstalledStatusUpdate => '업데이트 있음';

  @override
  String get workshopInstalledStatusWithdrawn => '이 버전은 철회됐어요';

  @override
  String get workshopInstalledStatusOtherOrigin => '다른 워크숍 출처';

  @override
  String get workshopInstalledStatusNotListed => '현재 워크숍에 없음';

  @override
  String get workshopInstalledStatusCompanionOff => '컴패니언 작품 일시 중지됨';

  @override
  String get workshopInstalledStatusRewritten => '워크숍의 같은 버전과 내용 불일치';

  @override
  String get workshopInstalledStatusRemoving => '제거 중…';

  @override
  String get workshopInstalledStatusRemoveFailed => '제거 실패';

  @override
  String get workshopInstalledStatusRemoved => '제거됨';

  @override
  String get workshopInstalledIssueBroken => '패키지가 손상됐어요';

  @override
  String get workshopInstalledIssueUnreadable => '패키지를 읽을 수 없어요';

  @override
  String get workshopInstalledIssueRecord => '설치 기록이 일치하지 않아요';

  @override
  String get workshopInstalledIssueOther => '이 항목에 문제가 있어요';

  @override
  String get workshopInstalledNoteBroken => '이 패키지가 손상되어 정상 작동하지 않을 수 있어요.';

  @override
  String get workshopInstalledNoteUnreadable => '이 패키지의 파일을 읽지 못했어요.';

  @override
  String get workshopInstalledNoteRecord => '이 항목의 설치 기록이 일치하지 않아요.';

  @override
  String get workshopInstalledNoteOther => '이 항목에 문제가 있어 추가 정보를 읽을 수 없어요.';

  @override
  String get workshopInstalledNoteUntrusted => '설치 기록을 신뢰할 수 없어 여기에서 제거할 수 없어요.';

  @override
  String get workshopInstalledNoteOtherOrigin => '다른 워크숍에서 설치한 항목이라 여기에서 업데이트를 확인할 수 없어요.';

  @override
  String get workshopInstalledNoteNotListed => '현재 워크숍 목록에 없지만, 이 기기에 설치된 항목은 그대로 사용할 수 있어요.';

  @override
  String get workshopInstalledNoteRewritten => '워크숍의 같은 버전과 내용이 다르지만, 이 기기에 설치된 항목은 변경되지 않았어요.';

  @override
  String get workshopInstalledNoteMinApp => '현재 워크숍의 버전을 설치하려면 앱을 업데이트해야 해요.';

  @override
  String get workshopInstalledNoteUnavailable => '현재 워크숍의 버전은 지금 설치할 수 없어요.';

  @override
  String get workshopInstalledNoteGone => '이 항목은 이미 기기에서 삭제됐어요.';

  @override
  String get workshopInstalledNoteUnread => '지금은 기기의 설치 기록을 읽을 수 없어 방금 전 상태를 보여드려요.';

  @override
  String workshopInstalledRemoveFailed(String reason) {
    return '제거하지 못했어요. $reason';
  }

  @override
  String get workshopInstalledFactKind => '유형';

  @override
  String get workshopInstalledFactId => '작품 ID';

  @override
  String get workshopInstalledFactOrigin => '출처';

  @override
  String get workshopInstalledFactLocalId => '로컬 ID';

  @override
  String workshopInstalledRemoveTitle(String title) {
    return '\'$title\' 제거할까요?';
  }

  @override
  String get workshopInstalledRemoveMessage => '이 기기에 설치된 항목이 삭제돼요. 다시 쓰려면 워크숍에서 새로 받아야 해요.';

  @override
  String get workshopInstalledRemoveNoReinstall => '현재 워크숍에서 찾을 수 없어 제거하면 다시 설치하지 못할 수 있어요.';

  @override
  String get workshopInstalledRemovedRefreshIssue => '제거했지만 목록을 새로고침하지 못했어요. 아래로 당겨 새로고침해 주세요.';

  @override
  String get workshopInstalledRemovedLocalIssue => '제거했지만 일부 화면에 반영되지 않았어요. 앱을 다시 열면 최신 상태가 돼요.';

  @override
  String get workshopInstalledDismissFailure => '확인';

  @override
  String get workshopInstalledShareSetup => '내 구성 공유';

  @override
  String get workshopInstalledShareSetupHint => '설치된 워크숍 작품과 플러그인을 하나의 공유 코드로 묶어 공유해요';

  @override
  String get workshopMinePublish => '작품 제출';

  @override
  String get workshopMinePublishHint => '심사를 통과하면 \'둘러보기\'에 표시돼요';

  @override
  String get workshopMineCreatorStats => '작품 통계';

  @override
  String get workshopMineCreatorWorks => '승인된 작품';

  @override
  String get workshopMineCreatorDownloads => '총 설치';

  @override
  String get workshopMineCreatorLikes => '총 좋아요';

  @override
  String get workshopMineSignInTitle => '제출 내역은 GitHub 계정에 연결돼요';

  @override
  String get workshopMineSignInMessage => '로그인하면 내가 올린 작품을 확인할 수 있어요.';

  @override
  String get workshopMineConsentTitle => '한 단계만 더 확인해 주세요';

  @override
  String get workshopMineConsentMessage => '워크숍이 GitHub 로그인 자격 증명으로 본인 여부를 확인해요. 동의하면 내 제출 내역을 볼 수 있어요.';

  @override
  String get workshopMineConsentAction => '자세히 보기';

  @override
  String get workshopMineEmptyTitle => '아직 제출한 작품이 없어요';

  @override
  String get workshopMineEmptyMessage => '직접 만든 펫이나 컴패니언이 있다면 올려서 모두와 공유해 보세요.';

  @override
  String get workshopMineEmptyFiltered => '해당 상태의 제출 내역이 없어요';

  @override
  String get workshopMineLoadFailed => '제출 내역을 불러오지 못했어요';

  @override
  String get workshopMineStale => '최신 내용을 불러오지 못해 이전에 불러온 내역을 보여드려요.';

  @override
  String get workshopMineLoadMore => '더 보기';

  @override
  String get workshopMineStatusPending => '심사 중';

  @override
  String get workshopMineStatusApproved => '승인됨';

  @override
  String get workshopMineStatusRejected => '반려됨';

  @override
  String get workshopMineStatusWithdrawn => '철회됨';

  @override
  String get workshopMineStatusDraft => '임시 저장';

  @override
  String get workshopMineDetailTitle => '제출 상세';

  @override
  String get workshopMineRefreshOne => '이 항목 새로고침';

  @override
  String get workshopMineAboutPending => '제출이 완료되어 심사를 기다리고 있어요. 승인되면 \'둘러보기\'에 표시돼요.';

  @override
  String get workshopMineAboutApproved => '심사를 통과했어요. 현재 공개 여부는 \'둘러보기\'에 표시된 상태를 기준으로 확인해 주세요.';

  @override
  String get workshopMineAboutRejected => '심사를 통과하지 못했어요.';

  @override
  String get workshopMineAboutWithdrawn => '철회되어 복구할 수 없어요.';

  @override
  String get workshopMineAboutDraft => '파일 업로드가 완료되지 않아 심사에 들어가지 않았어요.';

  @override
  String get workshopMineReviewReason => '심사 의견';

  @override
  String get workshopMineWithdrawReason => '철회 사유';

  @override
  String get workshopMineWithdrawReasonHint => '예: 잘못된 파일 업로드, 수정 후 재등록 예정';

  @override
  String get workshopMineCreatedAt => '제출 일시';

  @override
  String get workshopMineUpdatedAt => '최근 업데이트';

  @override
  String get workshopMineDetailStale => '이 항목을 새로고침하지 못해 이전 상태를 보여드려요.';

  @override
  String get workshopMineAccountChanged => '계정이 변경됐어요';

  @override
  String get workshopMineAccountChangedMessage => '이 제출 내역은 이전 계정에 속해 있어 더 이상 표시하지 않아요.';

  @override
  String get workshopMineWithdraw => '제출 철회';

  @override
  String get workshopMineWithdrawConfirmTitle => '이 제출을 철회할까요?';

  @override
  String workshopMineWithdrawConfirmMessage(String title) {
    return '철회하면 되돌릴 수 없어요. \'$title\' 작품이 이미 공개된 경우 누구도 이 버전을 다운로드할 수 없게 되며, 같은 버전 번호로 다시 게시할 수 없어요.';
  }

  @override
  String get workshopMineWithdrawConfirm => '철회';

  @override
  String get workshopMineWithdrawing => '철회하는 중…';

  @override
  String get workshopMineWithdrawDone => '제출을 철회했어요';

  @override
  String get workshopMineWithdrawUnknown => '철회되었는지 확실하지 않아요. 중복 철회하지 말고 먼저 결과를 확인해 주세요.';

  @override
  String get workshopMineWithdrawQuery => '결과 확인';

  @override
  String get workshopMineWithdrawStill => '아직 철회되지 않은 것으로 확인됐어요. 필요하면 다시 철회할 수 있어요.';

  @override
  String get workshopMineWithdrawReconciled => '현재 철회된 상태로 확인됐어요.';

  @override
  String get workshopMineReasonEmpty => '먼저 사유를 입력해 주세요.';

  @override
  String workshopMineReasonTooLong(String max) {
    return '최대 $max자까지 입력할 수 있어요. 글자 수를 줄여 주세요.';
  }

  @override
  String get workshopMineReasonBadChars => '사용할 수 없는 문자가 포함되어 있어요. 삭제한 뒤 다시 시도해 주세요.';

  @override
  String get workshopMineReasonRejected => '입력한 사유가 접수되지 않았어요. 내용을 수정한 뒤 다시 시도해 주세요.';

  @override
  String workshopReportTarget(String title, String version) {
    return '$title · $version';
  }

  @override
  String get workshopReportReason => '신고 사유';

  @override
  String get workshopReportReasonHint => '저작권 침해, 부적절한 콘텐츠 등 문제 내용을 알려 주세요';

  @override
  String get workshopReportNote => '검토자가 신고 내용을 확인해요. 신고만으로 작품이 자동 삭제되지는 않아요.';

  @override
  String get workshopReportSubmit => '신고 제출';

  @override
  String get workshopReportSending => '제출 중…';

  @override
  String get workshopReportDone => '신고가 접수됐어요. 검토자가 확인할 예정이에요.';

  @override
  String get workshopReportSignInTitle => '신고하려면 GitHub 계정이 필요해요';

  @override
  String get workshopReportSignInMessage => '로그인해야 신고를 제출할 수 있어요.';

  @override
  String get workshopReportConsentMessage => '워크숍이 GitHub 로그인 자격 증명으로 본인 여부를 확인해요. 동의하면 신고할 수 있어요.';

  @override
  String get workshopReportUnknownTitle => '접수 여부를 확인할 수 없어요';

  @override
  String get workshopReportUnknownMessage => '이전 신고가 접수되었는지 확인할 수 없어요. 다시 보내면 중복 신고가 될 수 있어요.';

  @override
  String workshopReportUnknownOther(String id, String version) {
    return '당시 신고한 대상은 $id $version 버전이에요.';
  }

  @override
  String get workshopReportUnknownAgain => '중복될 수 있음을 확인했어요, 다시 작성하기';

  @override
  String get workshopPublishTitle => '작품 제출';

  @override
  String get workshopPublishClosedTitle => '현재 워크숍에서 작품 제출을 받지 않고 있어요';

  @override
  String get workshopPublishClosedMessage => '이미 제출한 작품은 \'내 업로드\'에서 계속 확인할 수 있어요.';

  @override
  String get workshopPublishSignInTitle => '먼저 GitHub 계정으로 로그인해 주세요';

  @override
  String get workshopPublishSignInMessage => '워크숍은 GitHub 계정으로 제출자를 확인해요.';

  @override
  String get workshopPublishProfileTitle => 'GitHub 계정 정보를 아직 불러오지 못했어요';

  @override
  String get workshopPublishProfileMessage => '작품을 제출하려면 먼저 계정 정보를 불러와야 해요.';

  @override
  String get workshopPublishCheckFailedTitle => '이전 제출 기록을 읽지 못했어요';

  @override
  String get workshopPublishCheckLocked => '중복 제출을 막기 위해 이전 기록을 먼저 확인해야 계속할 수 있어요.';

  @override
  String get workshopPublishWaitingPrevious => '이전 작업이 아직 끝나지 않았어요. 잠시만 기다려 주세요.';

  @override
  String get workshopPublishChooseTitle => '제출할 작품 선택';

  @override
  String get workshopPublishCompanionCurrent => '현재 컴패니언';

  @override
  String get workshopPublishSourcesEmptyTitle => '이 기기에 제출할 수 있는 항목이 없어요';

  @override
  String get workshopPublishSourcesEmptyMessage => '이 기기의 테마, 픽셀 펫, 컴패니언을 제출하거나 ZIP 파일을 직접 선택할 수 있어요.';

  @override
  String get workshopPublishFromFile => '파일에서 선택';

  @override
  String get workshopPublishFromFileHint => '테마, 펫, 컴패니언 ZIP 파일 (미리 가져오지 않아도 돼요)';

  @override
  String get workshopPublishTitleEnHelper => '선택 입력, 비워 두면 중국어 이름이 사용돼요';

  @override
  String get workshopPublishAuthorHelper => '선택 입력, 비워 두면 GitHub 사용자 이름이 사용돼요';

  @override
  String get workshopPublishLicenseHelper => '선택 입력, 기본값은 \'제작자 허가\'예요';

  @override
  String get workshopPublishSourcesIssue => '이 기기에서 제출할 수 있는 항목을 읽지 못했어요.';

  @override
  String get workshopPublishThemesIssue => '이 기기의 테마 팩을 읽지 못했어요.';

  @override
  String get workshopPublishPetsIssue => '이 기기의 픽셀 펫을 읽지 못했어요.';

  @override
  String get workshopPublishCompanionIssue => '이 기기의 컴패니언을 읽지 못했어요.';

  @override
  String get workshopPublishNoCompanion => '이 기기에 아직 컴패니언이 없어요. 먼저 \'컴패니언 하우스\'에서 초대해 주세요.';

  @override
  String get workshopPublishSectionSource => '제출 항목';

  @override
  String get workshopPublishChange => '변경';

  @override
  String get workshopPublishSectionNames => '이름';

  @override
  String get workshopPublishTitleZh => '중국어 이름';

  @override
  String get workshopPublishTitleEn => '영어 이름';

  @override
  String get workshopPublishSectionInfo => '작품 정보';

  @override
  String get workshopPublishId => '작품 ID';

  @override
  String get workshopPublishIdHelper => '선택 입력, 비워 두면 자동 생성돼요. 소문자, 숫자, 하이픈(-)만 사용할 수 있어요';

  @override
  String get workshopPublishAuthor => '제작자';

  @override
  String get workshopPublishLicenseAuthor => '제작자 허가';

  @override
  String get workshopPublishSourceLink => '출처 링크';

  @override
  String get workshopPublishSourceHelper => '선택 입력, 비워 두면 GitHub 프로필 링크가 사용돼요. https:// 로 시작해야 해요';

  @override
  String get workshopPublishSectionAbout => '소개 (선택)';

  @override
  String get workshopPublishCategory => '카테고리';

  @override
  String get workshopPublishCategoryHelper => '선택 입력, 다른 사용자가 카테고리별로 작품을 찾기 쉬워져요';

  @override
  String get workshopPublishTags => '태그';

  @override
  String get workshopPublishTagsHelper => '쉼표로 구분, 최대 8개';

  @override
  String get workshopPublishRecommendedTags => '추천 태그';

  @override
  String get workshopPublishNext => '다음';

  @override
  String get workshopPublishPreparing => '패키징 중…';

  @override
  String get workshopPublishBadTitle => '이름을 입력해 주세요 (최대 120자)';

  @override
  String get workshopPublishBadId => '소문자, 숫자, 하이픈(-)만 사용할 수 있어요 (최대 40자)';

  @override
  String get workshopPublishBadVersion => '1.0.0 형식으로 버전을 입력해 주세요';

  @override
  String get workshopPublishBadAuthor => '제작자를 입력해 주세요 (최대 256자)';

  @override
  String get workshopPublishBadLicense => '라이선스를 선택해 주세요';

  @override
  String get workshopPublishBadSource => 'https:// 로 시작하는 링크를 입력해 주세요';

  @override
  String get workshopPublishBadDescription => '소개는 최대 512자까지 입력할 수 있어요';

  @override
  String get workshopPublishBadCategory => '올바른 카테고리를 선택해 주세요';

  @override
  String get workshopPublishBadTags => '태그는 중복 없이 최대 8개, 각 32자 이내로 입력해 주세요';

  @override
  String get workshopPublishBadRights => '먼저 이 콘텐츠를 공유할 권한이 있는지 확인해 주세요';

  @override
  String get workshopPublishFiles => '패키지 내 파일';

  @override
  String get workshopPublishEdit => '정보 수정';

  @override
  String get workshopPublishRights => '이 콘텐츠를 공유할 권한이 있음을 확인해요';

  @override
  String get workshopPublishReviewNote => '제출 후 워크숍 심사를 거치며, 승인되면 공개돼요.';

  @override
  String get workshopPublishSubmit => '제출';

  @override
  String get workshopPublishPhaseWorking => '처리 중…';

  @override
  String get workshopPublishPhaseUploading => '업로드 중';

  @override
  String get workshopPublishPhaseWaiting => '전송을 마쳤어요. 워크숍 확인을 기다리는 중…';

  @override
  String get workshopPublishStay => '이 페이지를 나가도 중단되지 않아요.';

  @override
  String get workshopPublishDoneTitle => '워크숍에 제출됐어요. 심사를 기다리고 있어요';

  @override
  String get workshopPublishDoneMessage => '진행 상태는 \'내 업로드\'에서 확인할 수 있어요.';

  @override
  String get workshopPublishBackToMine => '내 업로드로 돌아가기';

  @override
  String get workshopPublishApprovedTitle => '이 제출이 심사를 통과했어요';

  @override
  String get workshopPublishApprovedMessage => '실제 공개 여부는 \'둘러보기\' 페이지에서 확인해 주세요.';

  @override
  String get workshopPublishRejectedTitle => '이 제출은 심사를 통과하지 못했어요';

  @override
  String get workshopPublishWithdrawnTitle => '이 제출은 이미 철회됐어요';

  @override
  String workshopPublishReason(String reason) {
    return '사유: $reason';
  }

  @override
  String get workshopPublishAgain => '다시 제출';

  @override
  String get workshopPublishAgainMessage => '내용을 수정한 뒤 다시 제출할 수 있어요.';

  @override
  String get workshopPublishRecordKept => '결과는 확인됐지만 기기의 제출 기록을 지우지 못했어요.';

  @override
  String get workshopPublishLeftovers => '기기의 임시 파일을 정리하지 못했어요.';

  @override
  String get workshopPublishPendingTitle => '완료되지 않은 제출이 있어요';

  @override
  String get workshopPublishPendingMessage => '이전 제출이 끝나지 않았어요. 계속 진행하면 같은 내용으로 이어지며 중복 제출되지 않아요.';

  @override
  String get workshopPublishPendingLocked => '이번 제출 내용은 현재 잠겨 있어 수정하거나 바꿀 수 없어요. 문제가 해결되면 이어서 제출할 수 있어요.';

  @override
  String get workshopPublishPendingUnsent => '아직 전송되지 않았어요. 문제가 해결되면 이어서 제출하거나, 돌아가서 정보를 수정하고 다른 항목을 고를 수 있어요.';

  @override
  String get workshopPublishEditUnsent => '돌아가서 수정';

  @override
  String get workshopPublishUnknownTitle => '제출되었는지 확인할 수 없어요';

  @override
  String get workshopPublishUnknownMessage =>
      '워크숍 응답이 없어 결과를 알 수 없어요.\n\n\'결과 확인\'을 누르면 같은 제출 건을 조회해요. 이미 접수됐다면 중복되지 않고, 미완료 상태라면 이어서 제출해요.';

  @override
  String get workshopPublishContinue => '제출 이어가기';

  @override
  String get workshopPublishCheckResult => '결과 확인';

  @override
  String get workshopPublishCheckAgain => '다시 조회';

  @override
  String get workshopPublishErrorInvalid => '수정이 필요한 항목이 있어요.';

  @override
  String get workshopPublishErrorMismatch => '패키징 결과가 입력한 정보와 일치하지 않아요. 다시 시도해 주세요.';

  @override
  String get workshopPublishErrorPending => '완료되지 않은 제출이 있어요. 먼저 마무리해 주세요.';

  @override
  String get workshopPublishErrorTooLarge => '작품 패키지가 워크숍 용량 제한을 초과했어요.';

  @override
  String get workshopPublishErrorMetadata => '입력 정보가 워크숍 검증을 통과하지 못했어요. 수정한 뒤 다시 시도해 주세요.';

  @override
  String get workshopPublishErrorNotReady => '아직 준비되지 않았어요. 잠시 후 다시 시도해 주세요.';

  @override
  String get workshopPublishErrorAgain => '지금은 다시 제출할 수 없어요.';

  @override
  String get workshopPublishSectionPreview => '미리보기 이미지';

  @override
  String get workshopPublishPreviewSwitch => '워크숍에 미리보기 이미지 표시';

  @override
  String get workshopPublishPreviewIdle => '대기 애니메이션의 첫 프레임 사용';

  @override
  String get workshopPublishSectionCover => '표지 이미지 (선택)';

  @override
  String get workshopPublishCoverPick => '표지 이미지 선택';

  @override
  String get workshopPublishCoverHelper => 'JPEG, PNG, WebP 등을 지원하며 업로드 전 자동으로 크기를 조절해요. 선택하지 않으면 이름의 첫 글자가 표시돼요.';

  @override
  String get workshopPublishCoverGenerating => '표지를 생성하는 중이에요. 직접 선택할 수도 있어요.';

  @override
  String get workshopPublishCoverChosen => '제출 표지';

  @override
  String get workshopPublishCoverReplace => '교체';

  @override
  String get workshopPublishCoverRemove => '제거';

  @override
  String get workshopPublishCoverBadSize => '이미지가 비어 있거나 32 MB를 초과해요. 다른 이미지를 선택해 주세요.';

  @override
  String get workshopPublishCoverBadPng => '이미지가 손상됐거나 지원하지 않는 형식이에요. 다른 이미지를 선택해 주세요.';

  @override
  String get workshopPublishCoverBadDimensions => '이미지 해상도가 너무 높아요. 크기를 줄인 뒤 다시 선택해 주세요.';

  @override
  String get workshopPublishCoverUnreadable => '이 이미지를 읽지 못했어요. 다른 이미지를 선택해 주세요.';

  @override
  String get workshopPublishReviewPreviewIdle => '대기 애니메이션 첫 프레임';

  @override
  String get workshopPublishReviewPreviewNone => '미리보기 없음';

  @override
  String get workshopPublishErrorPreviewPet => '이 펫의 프레임 크기가 512 px를 초과해 미리보기를 만들 수 없어요. 미리보기를 끄면 정상적으로 제출할 수 있어요.';

  @override
  String get workshopPublishErrorPreviewConflict =>
      '컴패니언 패키지에 이미 preview.png가 있어 표지를 추가할 수 없어요. 표지를 제거하면 정상적으로 제출할 수 있어요.';

  @override
  String get workshopPublishErrorPreviewMissing => '선택한 미리보기 이미지를 찾을 수 없어요. 다시 선택하거나 미리보기 없이 제출해 주세요.';

  @override
  String get workshopPublishErrorPreviewUnsupported => '이 워크숍은 현재 미리보기 이미지를 받지 않아요. 미리보기를 제거하면 정상적으로 제출할 수 있어요.';

  @override
  String get workshopPublishLetGo => '이 기록 지우기';

  @override
  String get workshopPublishLetGoTitle => '이 기기의 기록을 지울까요?';

  @override
  String workshopPublishLetGoAccount(String worker) {
    return '이 기기에 저장된 $worker의 현재 GitHub 계정 미완료 기록만 삭제해요.';
  }

  @override
  String workshopPublishLetGoAll(String worker) {
    return '이 기기의 제출 기록을 읽을 수 없어요. 계속하면 $worker의 현재 GitHub 계정 기록뿐만 아니라 이 기기 모든 계정의 미완료 기록이 지워져요.';
  }

  @override
  String get workshopPublishLetGoFacts =>
      '워크숍에는 취소 요청이 전달되지 않아요. 이미 접수됐다면 \'내 업로드\'에 그대로 남고, 접수되지 않았다면 다시 제출해야 해요 (실제로 접수된 상태였다면 재제출 시 중복 등록될 수 있어요).';

  @override
  String get workshopPublishLetGoFactsKnown => '워크숍에는 취소 요청이 전달되지 않으며, 결과는 그대로 유지되고 해당 제출 건은 \'내 업로드\'에 남아요.';

  @override
  String get workshopPublishLetGoConfirm => '기록 지우기';

  @override
  String get workshopPublishLetGoDone => '이 기기의 기록을 지웠어요';

  @override
  String get workshopPublishLetGoStale => '기록이 방금 변경됐어요. 한 번 더 눌러 다시 확인해 주세요.';

  @override
  String get workshopPublishLetGoUnsupported => '이 버전에서는 여기에서 기록을 지울 수 없어요.';

  @override
  String get workspaceRecoveryTitle => '워크스페이스 인덱스 복구';

  @override
  String get workspaceRecoveryEnable => '복구 워크스페이스 인덱스 사용';

  @override
  String get workspaceRecoveryDisable => '원본 인덱스 다시 사용';

  @override
  String get workspaceRecoveryHint => '로컬 전용: 원본 워크스페이스 인덱스가 손상되었을 때 별도 복구 인덱스로 전환해 대화를 구출해요.';

  @override
  String get workspaceRecoveryActive => '복구 인덱스로 전환됨(원본 인덱스와 복구 인덱스 모두 유지돼요).';

  @override
  String get workspaceRecoveryWorking => '처리 중…';

  @override
  String get workspaceRecoveryEnableBody =>
      '로컬 엔진을 다시 시작하고 별도의 복구 인덱스로 전환해요. 원본 인덱스, 대화 파일, 플러그인, 자격 증명은 삭제되지 않아요.\n\n처음 켜면 남아 있는 폴더를 기준으로 목록을 다시 만들어요. 기존 워크스페이스 이름, 순서, 보관 상태는 이어지지 않으며 빈 폴더나 손실된 폴더는 보이지 않을 수 있어요. 로컬 그룹과 고정 설정은 유지돼요.\n\n참고: 이 기능은 장애를 우회할 뿐 원본 인덱스를 수리하지는 않아요.';

  @override
  String get workspaceRecoveryDisableBody =>
      '로컬 엔진을 다시 시작해 원본 워크스페이스 인덱스로 되돌려요. 이전 장애가 다시 나타날 수 있어요.\n\n복구 인덱스와 복구 중에 만든 대화는 모두 유지되지만 두 인덱스는 서로 동기화되지 않아요. 원본 인덱스에서는 새로 만든 세션이 보이지 않을 수 있으며 언제든 다시 전환할 수 있어요.';

  @override
  String get workspaceRecoveryEnableStart => '활성화 후 재시작';

  @override
  String get workspaceRecoveryDisableStart => '원본 인덱스로 재시작';

  @override
  String get workspaceRecoveryUnavailable => '현재 버전에서는 인덱스 복구를 지원하지 않아요. 엔진 상태를 확인하거나 앱을 업데이트해 주세요.';

  @override
  String get workspaceRecoveryRestartIncomplete => '모드는 전환했지만 이전 엔진이 완전히 멈췄는지 확인되지 않아 재시작하지 않았어요. 멈춘 뒤 수동으로 시작해 주세요.';

  @override
  String get workspaceRecoverySaveFailed => '인덱스 모드를 저장하지 못해 엔진을 재시작하지 않았어요. 엔진 상태와 로그를 확인해 주세요.';

  @override
  String get workspaceRecoveryFailed => '작업을 완료하지 못했어요. 엔진 상태와 로그를 확인해 주세요. 현재 적용된 모드는 이 페이지 표시를 기준으로 해요.';
}
