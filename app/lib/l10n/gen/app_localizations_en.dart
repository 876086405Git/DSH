// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class L10nEn extends L10n {
  L10nEn([String locale = 'en']) : super(locale);

  @override
  String get a11yRestoreTitle => 'Restore accessibility automatically';

  @override
  String get searchKwA11yRestore =>
      'accessibility,restore,reconnect,automatic recovery,permission,ADB,Shizuku,Sui,root';

  @override
  String get a11yRestoreNeedsGrant => 'Authorization required';

  @override
  String get a11yRestoreNotice =>
      'Once authorized, accessibility will be turned back on if disabled in system settings. To stop phone control, turn it off in DSH Go.';

  @override
  String get a11yRestoreForceStop => 'After a force stop, reopen DSH Go to restore the service.';

  @override
  String get a11yRestoreGrant => 'Authorize and enable';

  @override
  String get a11yRestoreGrantShizuku => 'Grant with Shizuku';

  @override
  String get a11yRestoreGrantShizukuPermission => 'Authorize Shizuku, then grant';

  @override
  String get a11yRestoreGrantAdb => 'Grant with Direct ADB';

  @override
  String get a11yRestoreRootNote => 'Uses the authorized root connection to grant only this permission.';

  @override
  String get a11yRestoreSetup => 'Set up Shizuku or wireless debugging';

  @override
  String get a11yRestoreWaiting => 'Allow the request in Shizuku';

  @override
  String get a11yRestoreWaitingSui => 'Allow the request in Sui';

  @override
  String get a11yRestoreComputer => 'Or connect to a computer and run once:';

  @override
  String get a11yRestoreCopy => 'Copy command';

  @override
  String get a11yRestoreCopied => 'Command copied';

  @override
  String get accessPickTitle => 'What should DSH Go help with?';

  @override
  String get accessPickMessage => 'Pick any, then turn each one on';

  @override
  String get accessPickConfirm => 'Turn on selected';

  @override
  String get accessSkip => 'Skip';

  @override
  String get accessFeatureFiles => 'Read and write phone files';

  @override
  String get accessFeatureFilesNeeds => 'Needs file access';

  @override
  String get accessFeaturePet => 'Pet over other apps';

  @override
  String get accessFeaturePetNeeds => 'Needs display over other apps';

  @override
  String get accessFeaturePhone => 'Phone control';

  @override
  String get accessFeaturePhoneNeeds => 'Needs accessibility and notifications';

  @override
  String get accessFeatureBackground => 'Keep running in background';

  @override
  String get accessFeatureBackgroundNeeds => 'Tells you when tasks finish; needs notifications and background access';

  @override
  String get accessFeatureVoice => 'Voice input';

  @override
  String get accessFeatureVoiceNeeds => 'Needs the microphone';

  @override
  String get accessFeatureAlerts => 'Reply alerts';

  @override
  String get accessFeatureAlertsNeeds => 'Needs notifications';

  @override
  String accessVoiceModel(int size) {
    return 'Works offline; downloads a voice model of about $size MB';
  }

  @override
  String get accessVoiceMetered => 'You\'re on mobile data; the download will use it';

  @override
  String get accessFilesRiskBody => 'AI can read and change your photos, downloads and documents.';

  @override
  String accessStepCount(int index, int total) {
    return '$index / $total';
  }

  @override
  String get accessTurnOn => 'Turn on';

  @override
  String get accessOpenSettings => 'Open settings';

  @override
  String get accessItsSet => 'It\'s set';

  @override
  String get accessOpenAgain => 'Open again';

  @override
  String get accessIsOn => 'On';

  @override
  String get accessNotOnYet => 'Not on yet';

  @override
  String get accessDidYouSet => 'Did you turn it on there?';

  @override
  String accessWhere(String path) {
    return 'Where: $path';
  }

  @override
  String get accessOpenFailed => 'Couldn\'t open system settings';

  @override
  String get accessMicTitle => 'Allow the microphone';

  @override
  String get accessMicWhy => 'For voice input';

  @override
  String get accessStorageTitle => 'Allow file access';

  @override
  String get accessStorageWhy => 'Lets AI read and write photos, downloads and documents';

  @override
  String get accessNotifyTitle => 'Allow notifications';

  @override
  String get accessNotifyWhy => 'Tells you when a task finishes or needs you';

  @override
  String get accessBatteryTitle => 'Allow background running';

  @override
  String get accessBatteryWhy => 'Tasks keep going when you switch apps';

  @override
  String get accessVendorBackgroundWhy => 'Keeps the system from cutting tasks off in the background';

  @override
  String get accessAutostartTitle => 'Allow auto-start';

  @override
  String get accessAutostartWhy => 'Lets DSH Go come back after the system clears it';

  @override
  String accessVivoAutostartPath(String app) {
    return 'Permission management › Auto-start › $app';
  }

  @override
  String accessXiaomiAutostartPath(String app) {
    return 'Manage apps › $app › Autostart';
  }

  @override
  String get accessA11yTitle => 'Turn on accessibility';

  @override
  String get accessA11yWhy => 'Phone control reads the screen and taps through it';

  @override
  String get accessPopupTitle => 'Allow pop-ups in background';

  @override
  String get accessPopupWhy => 'Brings you back to DSH Go when phone control is done';

  @override
  String accessVivoPopupPath(String app) {
    return 'Permission management › $app › Display pop-up windows in background';
  }

  @override
  String accessXiaomiPopupPath(String app) {
    return 'Manage apps › $app › Other permissions › Display pop-up windows while running in the background';
  }

  @override
  String get accessOverlayTitle => 'Allow display over other apps';

  @override
  String get accessOverlayWhy => 'Lets your pet appear over other apps';

  @override
  String get accessOverlayGreyed => 'Switch greyed out?';

  @override
  String get accessRestrictedTitle => 'Allow restricted settings first';

  @override
  String get accessRestrictedTap =>
      'In Accessibility, tap “DSH Phone Control”; when “Restricted setting” appears, tap OK';

  @override
  String get accessRestrictedMenu =>
      'In App info, tap the three dots at the top right and choose “Allow restricted settings”';

  @override
  String get accessRestrictedAdvanced =>
      'In App info, open “Advanced settings” and turn on “Allow restricted settings”';

  @override
  String get accessRestrictedBack => 'Back in Accessibility, turn on “DSH Phone Control”';

  @override
  String get accessRestrictedHelp => 'See how';

  @override
  String get accessOpenA11y => 'Open accessibility';

  @override
  String get accessOpenAppInfo => 'Open app info';

  @override
  String get accessStateOn => 'On';

  @override
  String get accessStateOff => 'Off';

  @override
  String get accessStateVisited => 'Visited';

  @override
  String get accessStateUnknown => 'Set up';

  @override
  String get accessSummaryAllSet => 'All set';

  @override
  String accessSummaryLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count still off', one: '1 still off');
    return '$_temp0';
  }

  @override
  String get accessSummaryMessage => 'Turn on the rest anytime in Settings › General › System permissions';

  @override
  String get accessFinishFailed => 'Couldn’t finish setup';

  @override
  String accessVoiceDownload(int size) {
    return 'The voice model (about $size MB) starts downloading once the engine is ready. Follow it in Settings › General › Voice input.';
  }

  @override
  String get accessPageTitle => 'System permissions';

  @override
  String get accessPageSubtitle => 'What each feature needs from Android';

  @override
  String get activityThinkingUntangle => 'Hmm… let me untangle this';

  @override
  String get activityThinkingWorkThrough => 'Let’s work through this';

  @override
  String get activityThinkingGears => 'Brain gears turning';

  @override
  String get activityThinkingSecond => 'Give me a second';

  @override
  String get activityThinkingSmoking => 'Brain’s working overtime';

  @override
  String get activityThinkingOnIt => 'Thinking, thinking';

  @override
  String get activityThinkingNoRush => 'One thought at a time';

  @override
  String get activityThinkingPonder => 'Let me ponder that';

  @override
  String get activityThinkingLogic => 'Sorting out the logic';

  @override
  String get activityThinkingBrain => 'Putting my brain to work';

  @override
  String get activityThinkingSort => 'Let me sort this out';

  @override
  String get activityThinkingMemory => 'Searching my memory';

  @override
  String get activityThinkingStorm => 'Brainstorming';

  @override
  String get activityThinkingSavor => 'Hmm… let that sink in';

  @override
  String get activityThinkingMoment => 'One moment, thinking';

  @override
  String get activityThinkingHeadScratch => 'Scratching my head…';

  @override
  String get activityThinkingPlayOut => 'Let’s see how this lands';

  @override
  String get activityThinkingLoading => 'Thoughts loading';

  @override
  String get activityThinkingMulling => 'Mulling it over';

  @override
  String get activityThinkingBreakDown => 'Hmm… let me break it down';

  @override
  String get activityThinkingTrain => 'All aboard the thought train';

  @override
  String get activityThinkingSomething => 'Hmm… there’s something here';

  @override
  String get activityThinkingJog => 'Taking this idea for a jog';

  @override
  String get activityThinkingPicture => 'Wait, I can picture it';

  @override
  String get activityThinkingBubbles => 'Thought bubbles';

  @override
  String get activityThinkingWaves => 'Brainwaves incoming';

  @override
  String get activityThinkingCoffee => 'Brain’s brewing coffee';

  @override
  String get activityThinkingDraft => 'Drafting it in my head';

  @override
  String get activityThinkingComing => 'Ah, it’s coming to me';

  @override
  String get activityThinkingBubbling => 'Ideas bubbling up';

  @override
  String get activityThinkingTackle => 'Rolling up my sleeves';

  @override
  String get activityThinkingSpark => 'A spark of an idea';

  @override
  String get activityThinkingLogicFirst => 'Let’s sort the logic first';

  @override
  String get activityThinkingLocate => 'Pinpointing it';

  @override
  String get activityThinkingInvestigate => 'Looking into it';

  @override
  String get activityThinkingGif => 'thinking.gif';

  @override
  String get activityThinkingLook => 'Lemme take a look';

  @override
  String get activityThinkingInteresting => 'Hmm… interesting';

  @override
  String get activityThinkingHands => 'Warming up my brain';

  @override
  String get activityThinkingFiveMinutes => 'Five minutes. Quite a project';

  @override
  String get activityThinkingSerious => 'Time to get serious';

  @override
  String get activityThinkingTricky => 'This is a bit tricky';

  @override
  String get activityThinkingAscend => 'Reaching a higher plane';

  @override
  String get activityThinkingAlmostPromise => 'Almost there, promise';

  @override
  String get activityThinkingLongWay => 'Took the scenic route';

  @override
  String get activityThinkingWrapping => 'Wrapping things up';

  @override
  String get activityThinkingSong => 'Give me one song’s worth';

  @override
  String get activityThinkingBigMove => 'Preparing the big move';

  @override
  String get activityThinkingSimple => 'Easy request. Or is it?';

  @override
  String get activityThinkingOneMinute => 'One minute, still thinking';

  @override
  String get activityThinkingChallenge => 'Now that’s a challenge';

  @override
  String get activityThinkingDig => 'Let me dig a little deeper';

  @override
  String get activityThinkingNotSimple => 'There’s more to this';

  @override
  String get activityThinkingDeep => 'Going down the rabbit hole';

  @override
  String get activityThinkingBurning => 'Brain cells firing away';

  @override
  String get activityThinkingNearlyClear => 'Almost cracked it';

  @override
  String get activityThinkingTwisty => 'This one’s a little twisty…';

  @override
  String get activityThinkingWorkout => 'Giving my brain a workout…';

  @override
  String get activityThinkingStay => 'Stay with me, almost there';

  @override
  String get activityThinkingCloser => 'Let me think this through';

  @override
  String get activityThinkingThirtySeconds => '30 seconds in, staying cool';

  @override
  String get activityThinkingSoon => 'Hang tight, nearly there';

  @override
  String get activityThinkingAnotherPass => 'Let me take another pass';

  @override
  String get activityThinkingTrack => 'Locked in, still on track';

  @override
  String get activityThinkingLead => 'Getting somewhere';

  @override
  String get activityThinkingCircles => 'Going in circles…';

  @override
  String get activityThinkingAnyMoment => 'Any moment now';

  @override
  String get activityThinkingStillLocate => 'Still narrowing it down';

  @override
  String get activityWaitingCall => 'Calling the model…';

  @override
  String get activityWaitingOnWay => 'Model’s on its way';

  @override
  String get activityWaitingSpeak => 'Waiting for a word…';

  @override
  String get activityWaitingWords => 'Finding the right words';

  @override
  String get activityWaitingAwake => 'Waking the model up…';

  @override
  String get activityWaitingStretch => 'Letting it stretch';

  @override
  String get activityWaitingYawn => 'The model just yawned';

  @override
  String get activityWaitingComing => 'Model: on my way';

  @override
  String get activityWaitingText => 'Waiting for the first words';

  @override
  String get activityWaitingQueue => 'Still in the queue';

  @override
  String get activityWaitingBrew => 'Something’s brewing';

  @override
  String get activityWaitingWater => 'Model’s taking a sip';

  @override
  String get activityWaitingWarmup => 'Letting it warm up';

  @override
  String get activityWaitingMeditate => 'Model’s meditating';

  @override
  String get activityWaitingBlink => 'Waiting for it to blink';

  @override
  String get activityWaitingMoment => 'It says, “one moment”';

  @override
  String get activityWritingWords => 'Finding the words';

  @override
  String get activityWritingTyping => 'Typing away';

  @override
  String get activityWritingInspired => 'Words flowing like magic';

  @override
  String get activityWritingOnIt => 'Writing, writing';

  @override
  String get activityWritingCareful => 'Choosing each word';

  @override
  String get activityWritingFlow => 'All in one flow';

  @override
  String get activityWritingPlain => 'Putting it in plain words';

  @override
  String get activityWritingIdeas => 'Putting ideas into words';

  @override
  String get activityWritingKeys => 'Tapping away';

  @override
  String get activityWritingAlmost => 'Almost done writing';

  @override
  String get activityWritingTell => 'Let me tell you';

  @override
  String get activityWritingFast => 'Writing up a storm';

  @override
  String get activityWritingBreeze => 'Words flying onto the page';

  @override
  String get activityWritingFormat => 'Tidying up the layout';

  @override
  String get activityNightAscend => 'Transcending bedtime…';

  @override
  String get activityNightHello => 'A little late-night hello';

  @override
  String get activityNightOwl => 'You’re a night owl too?';

  @override
  String get activityNightMoon => 'If the moon’s up, I’m up';

  @override
  String get activityNightSlow => 'Late-night brain, go easy';

  @override
  String get activityNightChampion => 'Night owl champion online';

  @override
  String get activityNightSleepy => 'Sleepy, but I’ve got this';

  @override
  String get activityNightMidnight => 'Still going past midnight';

  @override
  String get activityNightOpen => 'Open for the night shift';

  @override
  String get activityNightStars => 'Even the stars are asleep';

  @override
  String get activityNightDawn => 'Grinding into the small hours';

  @override
  String get activityWeekendChill => 'A little weekend chill';

  @override
  String get activityWeekendHere => 'Here on weekends too!';

  @override
  String get activityWeekendCompany => 'Here on days off too';

  @override
  String get activityWeekendOnline => 'No weekend shutdown';

  @override
  String get activityWeekendSneak => 'Sneaky weekend grind';

  @override
  String get activityWeekendWorking => 'Working on the weekend too?';

  @override
  String get activityWeekendMode => 'Weekend mode ON';

  @override
  String get activityWeekendBugs => 'Weekend bug fixing';

  @override
  String get activityWeekendSkin => 'Weekend-exclusive look';

  @override
  String get activityNewYearCheers => 'Happy New Year!';

  @override
  String get activityNewYearDay => 'Happy New Year';

  @override
  String get activityNewYearBugs => 'New year, new bugs';

  @override
  String get activityNewYearFirstLine => 'First line of code this year';

  @override
  String get activityNewYearWork => 'Here’s to a great start';

  @override
  String get activityValentineCode => 'Coding on Valentine’s Day too';

  @override
  String get activityValentineLove => 'Code is true love';

  @override
  String get activityValentineDate => 'No date today?';

  @override
  String get activityValentineKeyboard => 'Keyboards are my roses';

  @override
  String get activityPiDay => 'Happy π Day';

  @override
  String get activityPiCircle => 'Extra-round circles today';

  @override
  String get activityAprilFools => 'Happy April Fools’ Day';

  @override
  String get activityAprilBug => 'This bug’s a prank, right?';

  @override
  String get activityAprilErrors => 'Watch out for prank errors';

  @override
  String get activityAprilKidding => 'Just kidding, no errors';

  @override
  String get activityLaborWorking => 'Still working on Labor Day';

  @override
  String get activityLaborPride => 'A little pride in the work';

  @override
  String get activityLaborSpirit => 'Worker mode: all in';

  @override
  String get activityChildrenDay => 'Happy Children’s Day';

  @override
  String get activityChildrenHeart => 'We’re all kids at heart';

  @override
  String get activityChildrenCode => 'Cute code only today';

  @override
  String get activityProgrammerCheers => 'Happy 1024 Programmers’ Day';

  @override
  String get activityProgrammerDay => 'It’s Programmers’ Day';

  @override
  String get activityProgrammer1024 => '1024, happy coding day';

  @override
  String get activityProgrammerCode => 'Coding on our holiday too';

  @override
  String get activityHalloween => 'Happy Halloween';

  @override
  String get activityHalloweenTreat => 'Trick or treat';

  @override
  String get activityHalloweenCode => 'Code can be spooky too';

  @override
  String get activityChristmasEve => 'Happy Christmas Eve';

  @override
  String get activityChristmasEveThinking => 'Shipping on Christmas Eve';

  @override
  String get activityChristmasEveGift => 'Code tonight, gifts await';

  @override
  String get activityChristmas => 'Merry Christmas';

  @override
  String get activityChristmasCompany => 'Here with you for Christmas';

  @override
  String get activityChristmasEgg => 'A Christmas-only Easter egg';

  @override
  String get activityChristmasReindeer => 'Reindeer delivering code';

  @override
  String get activityYearEndEve => 'New Year’s Eve';

  @override
  String get activityYearEndLast => 'One last run this year';

  @override
  String get activityYearEndReady => 'Ready for the new year';

  @override
  String get activityYearEndSeeYou => 'See you next year!';

  @override
  String get activityZodiacRat => 'Rat';

  @override
  String get activityZodiacOx => 'Ox';

  @override
  String get activityZodiacTiger => 'Tiger';

  @override
  String get activityZodiacRabbit => 'Rabbit';

  @override
  String get activityZodiacDragon => 'Dragon';

  @override
  String get activityZodiacSnake => 'Snake';

  @override
  String get activityZodiacHorse => 'Horse';

  @override
  String get activityZodiacGoat => 'Goat';

  @override
  String get activityZodiacMonkey => 'Monkey';

  @override
  String get activityZodiacRooster => 'Rooster';

  @override
  String get activityZodiacDog => 'Dog';

  @override
  String get activityZodiacPig => 'Pig';

  @override
  String get activityLunarCheers => 'Happy Lunar New Year!';

  @override
  String get activityLunarCode => 'Still coding over New Year';

  @override
  String get activityLunarEnvelope => 'Red envelopes, please';

  @override
  String get activityLunarSpring => 'Happy Spring Festival';

  @override
  String get activityLunarGreeting => 'New Year greetings';

  @override
  String get activityLunarCodeGreeting => 'The code says Happy New Year';

  @override
  String get activityRareSsr => 'SSR! Rare Easter egg';

  @override
  String get activityRareUr => 'UR drop';

  @override
  String get activityRareLegend => 'Legendary drop!';

  @override
  String get activityRareOrange => 'Gold drop!';

  @override
  String get activityRareEgg => 'An Easter egg found you';

  @override
  String get activityRareChosen => 'The chosen moment';

  @override
  String get activityRareHidden => 'You found the hidden edition';

  @override
  String get activityRareChat => 'Secret chat unlocked';

  @override
  String get activityRareMax => 'Rarity MAX';

  @override
  String get activityRareLucky => 'Luck is on your side';

  @override
  String get activityRareCritical => 'Critical hit';

  @override
  String get activityRareNextLevel => 'Next-level thinking';

  @override
  String get activityFailCrash => 'Well, that went sideways';

  @override
  String get activityFailOops => 'Oops';

  @override
  String get activityFailRun => 'That didn’t run';

  @override
  String get activityFailTrip => 'A little stumble';

  @override
  String get activityFailWrong => 'That’s not right';

  @override
  String get activityFailHiccup => 'Hit a hiccup';

  @override
  String get activityFailBroken => 'That’s not working';

  @override
  String get activityFailLocal => 'It works on my machine';

  @override
  String get activityFailYesterday => 'It worked yesterday';

  @override
  String get activityFailTough => 'That’s a tough one';

  @override
  String get activityFailCrack => 'Well, that fell apart';

  @override
  String get activityFailPressure => 'Feeling the pressure';

  @override
  String get activityFailCareless => 'Got a little careless there';

  @override
  String get activityFailSlip => 'A slip of the keys';

  @override
  String get activityFailTryAgain => 'Let’s try another way';

  @override
  String get activityFailChance => 'Give me another shot';

  @override
  String get activityTestGreen => 'All tests green';

  @override
  String get activityTestAllGreen => 'All green. Nice';

  @override
  String get activityTestFirstTry => 'Passed first try!';

  @override
  String get activityTestNoErrors => 'No errors';

  @override
  String get activityTestPassed => 'It passed!';

  @override
  String get activityTestSolid => 'Looking solid';

  @override
  String get activityTestRed => 'Red. Let’s see what broke';

  @override
  String get activityTestInvestigate => 'Tests failed. Looking into it';

  @override
  String get activityTestStubborn => 'One stubborn test';

  @override
  String get activityTestFix => 'Red light. Back to fixing';

  @override
  String get activityGitCommitSave => 'Committed. Progress saved';

  @override
  String get activityGitSaved => 'Progress saved';

  @override
  String get activityGitCommitRelief => 'Committed. Peace of mind';

  @override
  String get activityGitPushed => 'Pushed';

  @override
  String get activityGitPushDone => 'Pushed. Off it goes';

  @override
  String get activityGitCodeOut => 'Code’s out the door';

  @override
  String get activityInstallDone => 'Dependencies installed';

  @override
  String get activityInstallInternet => 'Downloaded half the internet';

  @override
  String get activityInstallPackages => 'All packages present';

  @override
  String get activityMilestoneFive => 'Tools x5, getting into it';

  @override
  String get activityMilestoneTen => 'Tool combo x10';

  @override
  String get activityMilestoneTwenty => 'Tools x20, on a roll';

  @override
  String get activityMilestoneFifty => 'Tools x50, working overtime';

  @override
  String get activityRetryWait => 'Hang tight, retrying';

  @override
  String get activityRetryBackoff => 'Turned away. Backing off';

  @override
  String get activityRetryKnock => 'Knocking once more';

  @override
  String get activityRateLimited => 'Rate limited. Taking a break';

  @override
  String get activityRate429 => '429. A breather, then retry';

  @override
  String get activityRateQueue => 'Quite a queue today';

  @override
  String get activityCompactContext => 'Tidying up the context…';

  @override
  String get activityCompactBag => 'Organizing my backpack…';

  @override
  String get activityCompactSpace => 'Making some room';

  @override
  String get activityCompactMemory => 'Trimming my memory';

  @override
  String get activityCompactChats => 'Packing up old chats';

  @override
  String get activityReminderWater => 'Half an hour. Water break?';

  @override
  String get activityReminderTenMinutes => 'Ten minutes. Quite a task';

  @override
  String get activityDiffTitle => 'Turn changes';

  @override
  String get activityDiffCopied => 'Patch copied';

  @override
  String get activityDiffNoWrap => 'Don’t wrap lines';

  @override
  String get activityDiffWrap => 'Wrap lines';

  @override
  String get activityDiffCopy => 'Copy patch';

  @override
  String get activityDiffEmpty => 'Empty file, no changes to show';

  @override
  String get activityDiffNewFile => 'New file';

  @override
  String get activityDiffUnknownLines => 'Line numbers unknown';

  @override
  String get activityDiffCopyPath => 'Copy path';

  @override
  String get activityThinking => 'Thinking';

  @override
  String get activityReplyInterrupted => 'Reply (interrupted)';

  @override
  String get activityWaitingApproval => 'Waiting for approval';

  @override
  String get activityWaitingAnswer => 'Waiting for answer';

  @override
  String get activityWriting => 'Writing reply';

  @override
  String get activityThinkingNow => 'Thinking';

  @override
  String get activityRetrying => 'Retrying';

  @override
  String get activityCompacting => 'Compacting context';

  @override
  String get activityVerbRun => 'Run';

  @override
  String get activityVerbWrite => 'Write';

  @override
  String get activityVerbEdit => 'Edit';

  @override
  String get activityVerbImage => 'View image';

  @override
  String get activityVerbRead => 'Read';

  @override
  String get activityVerbFind => 'Find';

  @override
  String get activityVerbSearch => 'Search';

  @override
  String get activityVerbWebSearch => 'Search web';

  @override
  String get activityVerbWebView => 'View web';

  @override
  String get activityVerbSubagent => 'Send subagent';

  @override
  String get activityVerbTodo => 'Update to-dos';

  @override
  String get activitySecretHide => 'Hide key';

  @override
  String get activitySecretShow => 'Show key';

  @override
  String get activitySlashNoMatch => 'No matching command. Send as a message';

  @override
  String get activitySlashCommands => 'Commands';

  @override
  String get activitySlashEnterArgs => 'Enter arguments, then send';

  @override
  String get activitySlashRunIntent => 'Command · Run';

  @override
  String get activitySlashInsertIntent => 'Command · Insert';

  @override
  String get activitySlashSkillIntent => 'Skill · Insert';

  @override
  String get activityStepTitle => 'Step details';

  @override
  String get activityStepMissing => 'This step isn’t in the loaded history';

  @override
  String get activityStepQuestion => 'Question';

  @override
  String get activityStepSuccess => 'Succeeded';

  @override
  String get activityStepIncomplete => 'Incomplete';

  @override
  String get activityStepNeedsPermission => 'Needs permission';

  @override
  String get activityTools => 'Tools';

  @override
  String get activityStepDispatched => 'Dispatched';

  @override
  String get activityStepExecution => 'Execution';

  @override
  String get activityStepLocation => 'Location';

  @override
  String get activityStepArguments => 'Arguments';

  @override
  String get activityStepChanges => 'Changes';

  @override
  String get activityStepFullScreen => 'View full screen';

  @override
  String get activityStepReadContent => 'Content read';

  @override
  String get activityStepWrittenContent => 'Content written';

  @override
  String get activityStepError => 'Error';

  @override
  String get activityOutput => 'Output';

  @override
  String get activityStepResult => 'Result';

  @override
  String get activityStepDeclined => 'You declined this tool call';

  @override
  String get activityStepNoOutput => 'No output';

  @override
  String get activityStepStart => 'Started';

  @override
  String get activityDuration => 'Duration';

  @override
  String get activityFirstToken => 'First token';

  @override
  String get activityStepGeneration => 'Generation';

  @override
  String get activityStepSpeed => 'Speed';

  @override
  String get activityModel => 'Model';

  @override
  String get activityStepTiming => 'Timing';

  @override
  String get activityUsage => 'Usage';

  @override
  String get activityInput => 'Input';

  @override
  String get activityStepCacheHit => '  Cache hit';

  @override
  String get activityStepCacheMiss => '  Cache miss';

  @override
  String get activityStepCacheWrite => '  Cache write';

  @override
  String get activityStepReasoning => '  Reasoning';

  @override
  String get activityStepAnswer => '  Answer';

  @override
  String get activityStepThinking => 'Thinking';

  @override
  String get activityStepExplanation => 'Explanation';

  @override
  String get activityStepToolCalls => 'Tools called in this step';

  @override
  String get activityStepProcessing => 'Model is processing';

  @override
  String get activityApprovalAllowed => 'Allowed';

  @override
  String get activityApprovalUnanswered => 'No approval received';

  @override
  String get activityApprovalAnswered => 'Answered';

  @override
  String get activityToolRead => 'Read';

  @override
  String get activityToolWrite => 'Write';

  @override
  String get activityToolCall => 'Call tool';

  @override
  String get activityTraceTitle => 'Turn trajectory';

  @override
  String get activityTraceNotLoaded => 'This turn’s history hasn’t loaded yet';

  @override
  String get activityTraceOutputLimit => 'Output limit reached';

  @override
  String get activityTraceEngineRestarted => 'Interrupted by engine restart';

  @override
  String get activityTraceBlocked => 'Blocked';

  @override
  String get activityTraceHeading => 'Turn trajectory  ';

  @override
  String get activityTraceWaiting => 'Waiting for you';

  @override
  String get activityTraceNoSteps => 'No timed steps in this turn';

  @override
  String get activityUsageInputIncludesCache => 'Input includes cache hits';

  @override
  String get activityCacheHit => 'Cache hit';

  @override
  String get activitySummaryTodo => 'Updated to-dos';

  @override
  String get activityUsageBalance => 'DeepSeek balance';

  @override
  String get activityUsageContext => 'Context';

  @override
  String get activityUsageChat => 'This chat';

  @override
  String get activityUsageAfterMessage => 'Appears after you send a message';

  @override
  String get activityUsageWaiting => 'Waiting for context usage data';

  @override
  String get activityUsageProjected => 'Estimated next request';

  @override
  String get activityUsageLastRequest => 'Last request';

  @override
  String get activityUsageBreakdownEstimate => 'Items are estimated separately and may not sum to the exact total';

  @override
  String get activityUsageCumulativeInput => 'Total input';

  @override
  String get activityUsageContextFull => 'Context nearly full. Send /compact to compact it';

  @override
  String get activitySpanZero => '0 sec';

  @override
  String get activitySpanTiny => '<0.1 sec';

  @override
  String activityTokensTenThousands(String value) {
    return '${value}K';
  }

  @override
  String activityTokensHundredMillions(String value) {
    return '${value}M';
  }

  @override
  String activityUsageContextSemantics(String percent) {
    return 'Context $percent used, view usage';
  }

  @override
  String activityUsageSystemTokens(String tokens) {
    return 'System $tokens';
  }

  @override
  String activityUsageToolTokens(String tokens) {
    return 'Tools $tokens';
  }

  @override
  String activityUsageMessageTokens(String tokens) {
    return 'Messages $tokens';
  }

  @override
  String activityUsageTurns(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count turns total', one: '1 turn total');
    return '$_temp0';
  }

  @override
  String activityUsageCacheWriteTokens(String tokens) {
    return 'Cache write $tokens';
  }

  @override
  String activitySummaryCommands(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Ran $count commands',
      one: 'Ran 1 command',
    );
    return '$_temp0';
  }

  @override
  String activitySummaryEditedFiles(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Edited $count files',
      one: 'Edited 1 file',
    );
    return '$_temp0';
  }

  @override
  String activitySummaryReadFiles(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Read $count files', one: 'Read 1 file');
    return '$_temp0';
  }

  @override
  String activitySummarySearches(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Searched $count times',
      one: 'Searched 1 time',
    );
    return '$_temp0';
  }

  @override
  String activitySummaryWeb(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Used the web $count times',
      one: 'Used the web 1 time',
    );
    return '$_temp0';
  }

  @override
  String activitySummarySubagents(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Called subagents $count times',
      one: 'Called a subagent 1 time',
    );
    return '$_temp0';
  }

  @override
  String activitySummaryOther(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Other tools: $count calls',
      one: 'Other tools: 1 call',
    );
    return '$_temp0';
  }

  @override
  String activitySummaryTotal(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Used $count tools', one: 'Used 1 tool');
    return '$_temp0';
  }

  @override
  String activityDiffBlockMarker(int index, int total) {
    return '@@ Change $index/$total @@';
  }

  @override
  String activityDiffEditMarker(int index, int total) {
    return 'Edit $index of $total';
  }

  @override
  String activityTraceSpanSemantics(String title, String detail, String duration) {
    return '$title $detail, duration $duration';
  }

  @override
  String activityTraceGroupSemantics(String label, String duration) {
    return '$label, duration $duration';
  }

  @override
  String activityTraceEstimatedCost(String cost) {
    return '$cost (estimated at official rates)';
  }

  @override
  String activityTraceReasoningTokens(String tokens) {
    return 'Reasoning: $tokens';
  }

  @override
  String activityStepPosition(int turn, Object step) {
    return 'Turn $turn · Step $step';
  }

  @override
  String activityStepTokenSpeed(String speed) {
    return '$speed tokens/sec';
  }

  @override
  String activityStepRetryCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count times', one: '1 time');
    return '$_temp0';
  }

  @override
  String activityStepTruncated(String text, int count) {
    return '$text\n… (Showing first ${count}k chars; copy for full text)';
  }

  @override
  String activityStepLiveElapsed(String elapsed, String suffix) {
    return '$elapsed · In progress$suffix';
  }

  @override
  String activityStepCopySection(String title) {
    return 'Copy $title';
  }

  @override
  String activityStepCopiedSection(String title) {
    return 'Copied $title';
  }

  @override
  String activitySlashDescriptionArgs(String description) {
    return '$description · Enter arguments, then send';
  }

  @override
  String activitySpanSecondsText(String seconds) {
    return '$seconds sec';
  }

  @override
  String activitySpanSeconds(int seconds) {
    return '$seconds sec';
  }

  @override
  String activitySpanMinutesSeconds(int minutes, String seconds) {
    return '$minutes min $seconds sec';
  }

  @override
  String activitySpanHoursMinutes(int hours, String minutes) {
    return '$hours h $minutes min';
  }

  @override
  String activityCostUnderCent(String symbol) {
    return 'Under ${symbol}0.01';
  }

  @override
  String activityCostApprox(String symbol, String amount) {
    return '≈ $symbol$amount';
  }

  @override
  String activitySpanRetries(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Retried $count times',
      one: 'Retried 1 time',
    );
    return '$_temp0';
  }

  @override
  String activitySpanToolCalls(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Chose to call $count tools',
      one: 'Chose to call 1 tool',
    );
    return '$_temp0';
  }

  @override
  String activityRunningItems(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'among $count items', one: 'among 1 item');
    return '$_temp0';
  }

  @override
  String activityRetryAttempt(int count) {
    return 'Attempt $count';
  }

  @override
  String activityDiffFileCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count files', one: '1 file');
    return '$_temp0';
  }

  @override
  String activityDiffFileSemantics(String path, int added, int removed) {
    String _temp0 = intl.Intl.pluralLogic(added, locale: localeName, other: '$added lines added', one: '1 line added');
    String _temp1 = intl.Intl.pluralLogic(
      removed,
      locale: localeName,
      other: '$removed lines removed',
      one: '1 line removed',
    );
    return '$path, $_temp0, $_temp1';
  }

  @override
  String activityDiffEditNumber(int edit) {
    return 'Edit $edit';
  }

  @override
  String activityDiffHunkNumber(int index) {
    return 'Change $index';
  }

  @override
  String activityDiffFromLine(int line) {
    return 'From line $line';
  }

  @override
  String activityDiffEditCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Edited $count times',
      one: 'Edited 1 time',
    );
    return '$_temp0';
  }

  @override
  String activityLunarZodiac(String animal) {
    return 'Good luck in the Year of the $animal';
  }

  @override
  String activityReminderHours(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: '$hours hours straight. Take a break?',
      one: 'One hour straight. Take a break?',
    );
    return '$_temp0';
  }

  @override
  String get activityStepModelRequest => 'One model request';

  @override
  String activityStepModelRequestDetail(String detail) {
    return 'One model request · $detail';
  }

  @override
  String activityUsageEstimatedCost(String symbol, String amount) {
    return '≈ $symbol$amount';
  }

  @override
  String activitySlashCommandSemantics(String label, String name) {
    return '$label, /$name';
  }

  @override
  String get activityQuotaTitle => 'Subscription usage';

  @override
  String get activityQuotaRefresh => 'Refresh usage';

  @override
  String get activityQuotaPermissionDenied => 'This subscription can’t view usage';

  @override
  String get activityQuotaAuthError => 'Sign-in expired or denied—check your subscription login';

  @override
  String get activityQuotaNetworkError => 'Network error. Try again later.';

  @override
  String get activityQuotaRateLimited => 'Too many requests. Try again later.';

  @override
  String get activityQuotaLoading => 'Loading subscription usage…';

  @override
  String get activityQuotaUnavailable => 'Couldn’t load usage right now—try again shortly';

  @override
  String get activityQuotaUnsupported => 'This host doesn’t support usage lookup';

  @override
  String get activityQuotaSignedOut => 'Subscription is signed out';

  @override
  String get activityQuotaPrimary => 'Primary limit';

  @override
  String get activityQuotaSecondary => 'Secondary limit';

  @override
  String get activityQuotaFiveHour => '5 hours';

  @override
  String get activityQuotaSevenDay => '7 days';

  @override
  String get activityQuotaSevenDaySonnet => '7 days · Sonnet';

  @override
  String get activityQuotaSevenDayOpus => '7 days · Opus';

  @override
  String activityQuotaUsed(String value) {
    return '$value used';
  }

  @override
  String activityQuotaReset(String time) {
    return 'Resets: $time';
  }

  @override
  String get activityToolListSeparator => ', ';

  @override
  String get activityTipTapTrace => 'Tap this pill for the turn trace';

  @override
  String get activityTipHoldSpeed => 'Hold this pill for live speed';

  @override
  String get activityTipSteer => 'Send while running to steer live';

  @override
  String get activityTipSendModes => 'Hold Send to queue or interrupt';

  @override
  String get activityTipSlash => 'Type / to open slash commands';

  @override
  String get activityTipMention => 'Type @ to reference files or chats';

  @override
  String get activityTipCompact => 'Send /compact to free context';

  @override
  String get activityTipPlan => 'Send /plan to toggle plan mode';

  @override
  String get activityTipGoal => 'Send /goal to set a long-run goal';

  @override
  String get activityTipExport => 'Send /export to save chat as ZIP';

  @override
  String get activityTipSwipePanel => 'Swipe left for chat info & panel';

  @override
  String get activityTipHoldSettings => 'Hold Settings gear to search';

  @override
  String get activityTipFork => 'Hold a reply to fork or retry';

  @override
  String get activityTipEditResend => 'Hold your message to edit & resend';

  @override
  String get activityTipVoiceCall => 'Tap + for interruptible voice call';

  @override
  String get activityTipReadAloud => 'Tap Read Aloud below any reply';

  @override
  String get activityTipShareReplay => 'Shared links can replay & continue';

  @override
  String get activityTipArchiveRestore => 'Find archived chats via search';

  @override
  String get activityTipWebMode => 'Switch to full DSH Web anytime';

  @override
  String get activityTipRemoteHosts => 'Connect PCs via Remote or SSH';

  @override
  String get activityTipAllFeatures => 'Use the hub button for all tools';

  @override
  String get activityTipPetDrag => 'Drag the pet, or hold to swap it';

  @override
  String get activityTipCompanionPat => 'Pat your companion (zero tokens)';

  @override
  String get activityTipTavern => 'Import character cards in Tavern';

  @override
  String get activityTipWorkshop => 'Grab themes & pets in Workshop';

  @override
  String get activityTipSchedules => 'Use Schedules for recurring runs';

  @override
  String get activityTipAndroidFloatPet => 'Float a pet over apps for alerts';

  @override
  String get activityTipAndroidSnapAsk => 'Hold floating pet to snap & ask';

  @override
  String get activityTipAndroidPetJump => 'Double-tap floating pet to reply';

  @override
  String get activityTipAndroidPhoneControl => 'Phone Control lets AI tap for you';

  @override
  String get activityTipIosLiveActivity => 'Track runs on Dynamic Island';

  @override
  String get activityTipIosPetPip => 'Use Pet PiP when switching apps';

  @override
  String get activityTipIosLinux => 'Add Alpine Linux in Local Engine';

  @override
  String get activityTipIosPhoneControl => 'Phone Control uses local dev link';

  @override
  String get activityTipOhosSystemActions => 'System Actions opens apps for you';

  @override
  String get activityTipOhosLinux => 'Enable Linux in Settings for CLI';

  @override
  String get activityTipOhosWidget => 'Pin Companion card to home screen';

  @override
  String get androidShellTitle => 'Android Shell';

  @override
  String get androidShellEntryHint => 'Separate system-command channel, off by default';

  @override
  String get androidShellSubtitle =>
      'Run Android system commands on this phone via Shizuku or self-ADB (separate from Ubuntu bash).';

  @override
  String get androidShellEnable => 'Allow Android Shell';

  @override
  String get androidShellEnableHint =>
      'Independent of non-disruptive mode and screen confirmation.\n\nOnly adds an Android command channel; Ubuntu tools like bash and run_code keep working side by side.';

  @override
  String get androidShellConfirmationNote =>
      'Every command needs confirmation and may change system settings and files.';

  @override
  String get androidShellMasterOff => 'Turn on Phone control on the previous page first.';

  @override
  String get androidShellRiskTitle => 'Allow Android system commands?';

  @override
  String get androidShellRiskBody =>
      'Runs with the channel\'s actual UID and can modify apps, settings, and shared files—screen app rules can\'t fully block it.\n\nEvery command still needs native approval. Only allow commands you trust.';

  @override
  String get androidShellRiskAction => 'Allow Android Shell';

  @override
  String get androidShellBackend => 'Connection method';

  @override
  String get androidShellDetails => 'Details';

  @override
  String get androidShellReady => 'Connected';

  @override
  String get androidShellShizukuHint =>
      'Uses a running Shizuku (requires separate authorization). Doesn\'t need Android 14, accessibility, or non-disruptive mode.';

  @override
  String get androidShellAdb => 'Self-ADB';

  @override
  String get androidShellAdbHint =>
      'Connects to this phone\'s wireless debugging with the app\'s private ADB identity only.';

  @override
  String get androidShellInstalled => 'Shizuku installed';

  @override
  String get androidShellRunning => 'Shizuku running';

  @override
  String get androidShellGranted => 'Shizuku authorized';

  @override
  String get androidShellPaired => 'ADB paired';

  @override
  String get androidShellConnected => 'ADB connected';

  @override
  String get androidShellAuthorize => 'Request Shizuku authorization';

  @override
  String get androidShellAuthorizeHint =>
      'Install and start Shizuku first, then tap here to authorize dsh-Go. Opening or refreshing this page won\'t prompt.';

  @override
  String get androidShellStatus => 'Execution status';

  @override
  String get androidShellUid => 'Actual UID';

  @override
  String get androidShellUidUnknown => 'Not reported yet';

  @override
  String get androidShellRefresh => 'Refresh status';

  @override
  String get androidShellStop => 'Stop Android Shell';

  @override
  String get androidShellStopHint => 'Cancels running commands and stops Android Shell; screen control stays on.';

  @override
  String get androidShellPairingGuide =>
      'In Developer options → Wireless debugging, tap “Pair device with pairing code”. The code is one-time only—never saved or logged.';

  @override
  String get androidShellStartPairing => 'Open pairing guidance';

  @override
  String get androidShellPair => 'Enter pairing code';

  @override
  String get androidShellPairSubmit => 'Pair';

  @override
  String get androidShellPairCode => 'Six-digit pairing code';

  @override
  String get androidShellPairPort => 'Pairing port (optional)';

  @override
  String get androidShellPairPortHint =>
      'Port shown in the pairing dialog (not the main Wireless debugging port). Leave blank to auto-discover.';

  @override
  String get androidShellConnect => 'Connect ADB';

  @override
  String get androidShellConnectChannel => 'Connect selected channel';

  @override
  String get androidShellConnectPort => 'Connection port (optional)';

  @override
  String get androidShellConnectPortHint =>
      'Port under “IP address & port” on the Wireless debugging page (not the pairing port). Connects to this phone only; leave blank to auto-discover.';

  @override
  String androidShellErrorCode(String code) {
    return 'Error code: $code';
  }

  @override
  String androidShellLimits(int seconds, int bytes) {
    return 'Up to $seconds seconds and $bytes output bytes per command';
  }

  @override
  String get androidShellErrorDisabled => 'Android Shell is off.';

  @override
  String get androidShellErrorNotConnected => 'The selected channel is not connected.';

  @override
  String get androidShellErrorShizukuMissing => 'Install Shizuku first.';

  @override
  String get androidShellErrorShizukuStopped => 'Start Shizuku, then refresh the status.';

  @override
  String get androidShellErrorPermissionRequired => 'Explicit authorization in Shizuku is required.';

  @override
  String get androidShellErrorAdbNotPaired => 'Pair this phone with wireless debugging, then connect ADB.';

  @override
  String get androidShellErrorConnectFailed =>
      'Connection failed. Check the selected channel and wireless debugging port, then try again.';

  @override
  String get androidShellErrorIdentityChanged => 'The channel identity changed. Stop, then authorize or connect again.';

  @override
  String get androidShellErrorHelperStartFailed => 'The Android Shell helper failed to start. The command did not run.';

  @override
  String get androidShellErrorBusy => 'Another operation is in progress. Try again later or stop Android Shell.';

  @override
  String get androidShellErrorInvalidArguments =>
      'Invalid input: enter a 6-digit pairing code and a port from 1–65535.';

  @override
  String get androidShellErrorCancelled => 'The operation was cancelled.';

  @override
  String get androidShellErrorTimeout =>
      'The operation timed out. Verify its outcome first; never automatically retry a dispatched command.';

  @override
  String get androidShellErrorConfirmationDenied => 'The command was not approved.';

  @override
  String get androidShellErrorCleanupFailed =>
      'Cleanup didn\'t finish. Retry stopping before running any new commands.';

  @override
  String get androidShellErrorLocked => 'The phone is locked. Unlock it and retry.';

  @override
  String get androidShellErrorConfirmationUnavailable =>
      'Native confirmation cannot be shown. Return to the app and check notification permission.';

  @override
  String get androidShellErrorTransportLost =>
      'Channel disconnected. Check the outcome first—never auto-retry a sent command. Reconnect if needed.';

  @override
  String get androidShellErrorProtocolMismatch => 'This build doesn\'t support the Shell protocol. Update the app.';

  @override
  String get androidShellErrorNativeUnavailable => 'The Android Shell native module is unavailable in this build.';

  @override
  String get androidShellErrorInvalidResponse => 'No valid native status was received. Refresh or update the app.';

  @override
  String get androidShellErrorStopped => 'This round has ended or is paused. Turn it on again and retry.';

  @override
  String get androidShellErrorStopFailed => 'Stopping was not confirmed. Refresh the status and retry stopping.';

  @override
  String get androidShellErrorUnknown =>
      'The outcome could not be confirmed. Verify it first; never automatically retry a dispatched command.';

  @override
  String get androidBackgroundProtectionTitle => 'Enhanced background protection';

  @override
  String get androidBackgroundProtectionAudioHint =>
      'Plays silent audio in the background during local tasks. May use more battery.';

  @override
  String get androidBackgroundProtectionLocationHint =>
      'Uses coarse location to stay alive (never saved or sent); may use more battery. Turning off stops updates without revoking system permission.';

  @override
  String get androidBackgroundProtectionNeedsLocation =>
      'Location permission needed. Tap to allow it in app settings → Permissions.';

  @override
  String get androidBackgroundProtectionNeedsAlways =>
      'Background location isn’t active. Tap to set Location to “Allow all the time” in app settings.';

  @override
  String get backgroundProtectionDescription =>
      'Off by default. Runs only during background local tasks; the system may still pause them.';

  @override
  String get backgroundProtectionAudio => 'Silent audio protection';

  @override
  String get backgroundProtectionAudioHint =>
      'Plays silent audio during background tasks (uses more battery). Won’t interrupt recording, calls, or speech.';

  @override
  String get backgroundProtectionLocation => 'Background location protection';

  @override
  String get backgroundProtectionLocationHint =>
      'Requires “Always” location access (uses more battery and touches location privacy). Coordinates are never saved.';

  @override
  String get backgroundProtectionTask => 'Continuous task protection';

  @override
  String get backgroundProtectionTaskHint =>
      'Requests a system continuous task during local runs; availability depends on this build and system approval.';

  @override
  String get backgroundProtectionStatus => 'Current status';

  @override
  String get backgroundProtectionOff => 'Enhanced protection is off';

  @override
  String get backgroundProtectionReady => 'Ready. Starts automatically when a local task moves to the background.';

  @override
  String get backgroundProtectionAudioActive => 'Silent audio protection is running';

  @override
  String get backgroundProtectionLocationActive => 'Background location protection is running';

  @override
  String get backgroundProtectionBothActive => 'Silent audio and background location protection are running';

  @override
  String get backgroundProtectionTaskActive => 'System continuous task protection is running';

  @override
  String get backgroundProtectionLocationRestricted =>
      'Location is restricted by the system. Keep the app open or use a remote host.';

  @override
  String get backgroundProtectionNeedsAlways =>
      'Location protection isn’t active. Tap to set Location to “Always” in system settings.';

  @override
  String get backgroundProtectionLocationServicesOff => 'Location services are off. Tap to check system settings.';

  @override
  String get backgroundProtectionTaskUnavailable =>
      'This build can’t request continuous tasks. Keep the app open or use a remote host.';

  @override
  String get backgroundProtectionUnavailable =>
      'Protection unavailable—return to the app and retry, or use a remote host for long tasks.';

  @override
  String get backgroundProtectionCleanup => 'Wrapping up the previous protection session…';

  @override
  String get backgroundProtectionUpdateFailed => 'Couldn’t update background protection. Check status and retry.';

  @override
  String get remoteBackgroundProtectionTitle => 'Remote connection protection';

  @override
  String get remoteBackgroundAudioHint =>
      'Plays silent audio in the background (may use more battery). The system may still pause the connection.';

  @override
  String get remoteBackgroundLocationHint =>
      'Uses coarse background location only (never saved or sent). May use more battery.';

  @override
  String get remoteBackgroundLocationPermission => 'Grant background location access first.';

  @override
  String get botsFolderGone => 'This folder is gone';

  @override
  String get botsFolderReadFailed => 'Couldn’t read this folder';

  @override
  String get botsFolderOpenFailed => 'Couldn’t open this folder';

  @override
  String botsFolderCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count folders', one: '1 folder');
    return '$_temp0';
  }

  @override
  String get botsWorkingFolder => 'Working directory';

  @override
  String get botsFolderTeamDefault => 'Team workspace';

  @override
  String get botsFolderRoomDefault => 'Each Bot’s own directory';

  @override
  String get botsFolderHint => 'Folders on the connected host.';

  @override
  String get botsFolderCurrent => 'Current directory';

  @override
  String get botsFolderUnavailable => 'The connection or folder changed. Reopen to continue.';

  @override
  String get botsFolderNoChoices => 'No other folders on the host.';

  @override
  String get botsFolderConfirm => 'Use this working directory?';

  @override
  String get botsFolderRefused =>
      'The host refused this folder. It may be gone, inaccessible or protected. Choose another or retry.';

  @override
  String botsChildCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count child agents',
      one: '1 child agent',
    );
    return '$_temp0';
  }

  @override
  String get botsCurrentChat => 'Current chat';

  @override
  String botsSubagentCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count subagents', one: '1 subagent');
    return '$_temp0';
  }

  @override
  String botsRunningCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count running', one: '1 running');
    return '$_temp0';
  }

  @override
  String botsFailedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count failed', one: '1 failed');
    return '$_temp0';
  }

  @override
  String botsNestedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Includes $count child agents',
      one: 'Includes 1 child agent',
    );
    return '$_temp0';
  }

  @override
  String botsBackToParent(String title) {
    return 'Back to “$title”';
  }

  @override
  String botsTeamMemberCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Agent team, $count members',
      one: 'Agent team, 1 member',
    );
    return '$_temp0';
  }

  @override
  String get botsAgentTeam => 'Agent team';

  @override
  String botsSubagentRunningCount(int count, int running) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count subagents', one: '1 subagent');
    String _temp1 = intl.Intl.pluralLogic(running, locale: localeName, other: '$running running', one: '1 running');
    return '$_temp0, $_temp1';
  }

  @override
  String get botsSubagents => 'Subagents';

  @override
  String get botsNoSubagents => 'No subagents sent';

  @override
  String get botsOpenChatFirst => 'Open a chat first';

  @override
  String get botsTeamReadFailed => 'Couldn’t load the team';

  @override
  String get botsNoTeamOnHost => 'No agent team on this host';

  @override
  String get botsTeamNotEnabled => 'Agent team is off';

  @override
  String get botsTeamDescription => 'Agents work together on a shared task board';

  @override
  String get botsTeamEnabling => 'Turning on…';

  @override
  String get botsTeamEnable => 'Turn on team';

  @override
  String botsMembersWorking(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count members working',
      one: '1 member working',
    );
    return '$_temp0';
  }

  @override
  String get botsTeamStandby => 'All on standby';

  @override
  String get botsMembers => 'Members';

  @override
  String get botsTasks => 'Tasks';

  @override
  String get botsTeamRecordUnreadable => 'Couldn’t read a team record';

  @override
  String get botsMessages => 'Messages';

  @override
  String get botsOwner => 'Owner';

  @override
  String get botsTeamCreateHint => 'Ask AI to form a team in a chat';

  @override
  String get botsCurrent => 'Current';

  @override
  String get botsNoTasks => 'No tasks yet';

  @override
  String get botsTodo => 'To do';

  @override
  String get botsUnassigned => 'Unassigned';

  @override
  String botsTaskWaitingFor(String dependencies) {
    return 'Waiting for $dependencies';
  }

  @override
  String get botsWriteOverlap => 'Overlapping write scopes';

  @override
  String get botsWaitingDependencies => 'Waiting on dependencies';

  @override
  String get botsReadyToStart => 'Ready to start';

  @override
  String get botsTaskId => 'ID';

  @override
  String get botsDependencies => 'Dependencies';

  @override
  String get botsWriteScopes => 'Write scopes';

  @override
  String get botsMessagesReadFailed => 'Couldn’t load messages';

  @override
  String get botsNoMemberMessages => 'No messages between members yet';

  @override
  String get botsMessagesIncomplete => 'Some members’ messages didn’t load · Retry';

  @override
  String botsDateTime(String date, String time) {
    return '$date $time';
  }

  @override
  String get botsViewDetails => 'View details';

  @override
  String get botsAdmin => 'Admin';

  @override
  String get botsFullTextChanged => 'This conversation has changed';

  @override
  String get botsFullTextReopen => 'Open the message again';

  @override
  String get botsFullTextReadFailed => 'Couldn’t load the full text';

  @override
  String get botsShowAll => 'Show all';

  @override
  String get botsImagePlaceholder => '[Image]';

  @override
  String get botsSending => 'Sending';

  @override
  String get botsWriteOwn => 'Write your own';

  @override
  String get botsSubmit => 'Submit';

  @override
  String botsChooseModelFor(String name) {
    return 'Choose a model for $name';
  }

  @override
  String get botsModelGreeting => 'It’ll say hello once you choose';

  @override
  String get botsChooseModel => 'Choose model';

  @override
  String get botsSkipAnswer => 'Skip';

  @override
  String get botsBotGone => 'This bot is gone';

  @override
  String get botsWaitingModel => 'Choose a model';

  @override
  String get botsThinking => 'Thinking';

  @override
  String get botsMainBot => 'Main bot';

  @override
  String get botsIdle => 'Idle';

  @override
  String get botsAnsweredQuestion => 'You answered its question';

  @override
  String get botsEarlierMessages => 'Earlier messages';

  @override
  String botsComposerHint(String name) {
    return 'Message $name…';
  }

  @override
  String botsDeleteNamed(String name) {
    return 'Delete “$name”?';
  }

  @override
  String get botsDeleteBotBody => 'Its chats stay. Its memories move to the archive.';

  @override
  String get botsTokensToday => '24h tokens';

  @override
  String get botsMemoryUnit => 'Memories';

  @override
  String get botsRoomUnit => 'Group chats';

  @override
  String get botsProfile => 'Profile';

  @override
  String get botsModel => 'Model';

  @override
  String get botsBotName => 'Name';

  @override
  String get botsRole => 'Role';

  @override
  String get botsWriterExample => 'For example: Writer';

  @override
  String get botsInstructions => 'Instructions';

  @override
  String get botsInstructionsHint => 'How it should work';

  @override
  String get botsColor => 'Color';

  @override
  String get botsUsage => 'Usage';

  @override
  String get botsUsageScanning => 'Still counting older chats. Totals will fill in.';

  @override
  String get botsUsageRefresh => 'Refresh';

  @override
  String get botsToday => 'Last 24 hours';

  @override
  String get botsLastWeek => 'Last 7 days';

  @override
  String get botsLastMonth => 'Last 30 days';

  @override
  String botsMonthCalls(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Last 30 days · $count calls',
      one: 'Last 30 days · 1 call',
    );
    return '$_temp0';
  }

  @override
  String get botsFullRecord => 'Full record';

  @override
  String get botsEveryToolCall => 'Every tool call';

  @override
  String get botsUnsetMain => 'Unset main bot';

  @override
  String get botsSetMain => 'Set as main';

  @override
  String get botsDeleteBot => 'Delete bot';

  @override
  String get botsEffortOff => 'No thinking';

  @override
  String get botsEffortMinimal => 'Minimal';

  @override
  String get botsEffortLow => 'Low';

  @override
  String get botsEffortMedium => 'Medium';

  @override
  String get botsEffortHigh => 'High';

  @override
  String get botsEffortMax => 'Max';

  @override
  String botsNamedRecord(String name) {
    return '$name · Full record';
  }

  @override
  String get botsOrganizingNotes => 'Organizing notes';

  @override
  String get botsToolRun => 'run commands';

  @override
  String get botsToolRead => 'view files';

  @override
  String get botsToolEdit => 'edit files';

  @override
  String get botsToolSearch => 'search the web';

  @override
  String get botsToolBrowse => 'browse the web';

  @override
  String get botsToolMessage => 'contact other bots';

  @override
  String get botsToolGroup => 'chat with the group';

  @override
  String get botsToolMemory => 'organize memories';

  @override
  String get botsToolRecall => 'look through records';

  @override
  String get botsToolTeam => 'organize the team';

  @override
  String get botsToolAsk => 'ask you something';

  @override
  String get botsToolWork => 'work';

  @override
  String get botsJustNow => 'Just now';

  @override
  String botsCountHundredMillion(String value) {
    return '${value}M';
  }

  @override
  String botsCountTenThousand(String value) {
    return '${value}K';
  }

  @override
  String get botsModelNotSelected => 'Not selected';

  @override
  String botsYourPreview(String preview) {
    return 'You: $preview';
  }

  @override
  String botsEventWorking(String name) {
    return '$name started working';
  }

  @override
  String botsEventApproval(String name) {
    return '$name needs your approval';
  }

  @override
  String botsEventDone(String name) {
    return '$name finished working';
  }

  @override
  String botsEventStopped(String name) {
    return 'You stopped $name’s work';
  }

  @override
  String botsEventFailed(String name) {
    return '$name couldn’t answer';
  }

  @override
  String botsEventMissed(String name) {
    return '$name didn’t respond in time';
  }

  @override
  String botsEventLookup(String name) {
    return '$name looked through its chats';
  }

  @override
  String botsEventLookupQuery(String name, String query) {
    return '$name searched its chats for “$query”';
  }

  @override
  String botsEventResumed(String name) {
    return '$name resumed after restarting';
  }

  @override
  String botsEventCut(String name) {
    return '$name stopped after another restart interrupted it';
  }

  @override
  String get botsAutomation => 'Automation';

  @override
  String botsAutomationText(String text) {
    return 'Automation: $text';
  }

  @override
  String get botsOtherBot => 'Another bot';

  @override
  String botsMessageFrom(String name) {
    return 'Message from $name';
  }

  @override
  String botsEventReplied(String name) {
    return '$name replied';
  }

  @override
  String get botsGroupReplied => 'A reply in the group';

  @override
  String botsNamedGroupReplied(String name) {
    return 'A reply in “$name”';
  }

  @override
  String botsEventCalledStop(String name) {
    return '$name stopped the work';
  }

  @override
  String get botsChooseMember => 'Choose member';

  @override
  String get botsMentionMember => 'Mention member';

  @override
  String get botsRelayUnavailable => 'Bots aren’t available over Relay';

  @override
  String get botsUseSsh => 'Connect to this computer over SSH to use bots';

  @override
  String get botsTeamLoadFailed => 'Couldn’t load the bot team';

  @override
  String botsBotCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count bots', one: '1 bot');
    return '$_temp0';
  }

  @override
  String botsRoomCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count group chats', one: '1 group chat');
    return '$_temp0';
  }

  @override
  String get botsNewBot => 'New bot';

  @override
  String get botsGroupChat => 'Group chat';

  @override
  String get botsNewGroup => 'New group';

  @override
  String get botsDuplicateCreated => 'Copied. It will show up in the list shortly.';

  @override
  String get botsDuplicate => 'Duplicate Bot';

  @override
  String get botsDuplicateHint => 'Same settings, fresh chat and memory';

  @override
  String botsDuplicateNamed(String name) {
    return 'Duplicate $name?';
  }

  @override
  String get botsDuplicateBody =>
      'The new Bot keeps its job, instructions and model settings, starts with a fresh chat and personal memory, and gets its name from the host. When a model is available, it opens with a greeting.';

  @override
  String get botsChooseModelStart => 'Choose a model to start';

  @override
  String get botsNoChats => 'No chats yet';

  @override
  String botsUnreadCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count unread', one: '1 unread');
    return '$_temp0';
  }

  @override
  String get botsMainTag => 'Main';

  @override
  String get botsMemberNeedsApproval => 'A member needs approval';

  @override
  String botsNamedWorking(String name) {
    return '$name is working';
  }

  @override
  String botsNamesWorking(String names) {
    return '$names are working';
  }

  @override
  String botsMemberCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count members', one: '1 member');
    return '$_temp0';
  }

  @override
  String get botsUpdateRequired => 'DS Bot needs an update';

  @override
  String get botsInstall => 'Install DS Bot';

  @override
  String get botsUpdateForPhone => 'Update to use it on your phone';

  @override
  String get botsInstallDescription => 'Always-on bots, each with its own memory and role';

  @override
  String botsInstallOnHost(String host) {
    return 'Install on $host to get started';
  }

  @override
  String botsRunsOnHost(String host) {
    return 'Runs on $host';
  }

  @override
  String get botsInstalling => 'Installing';

  @override
  String get botsMemory => 'Memory';

  @override
  String get botsEditMemory => 'Edit memory';

  @override
  String get botsAddMemory => 'Add memory';

  @override
  String get botsMemoryReplyExample => 'For example: Keep replies short';

  @override
  String get botsMemoryDraftExample => 'For example: First draft by Friday';

  @override
  String botsMemoryCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Memory · $count', one: 'Memory · 1');
    return '$_temp0';
  }

  @override
  String get botsMemoryReadFailed => 'Couldn’t load memories';

  @override
  String get botsSummary => 'Summary';

  @override
  String get botsNoMemory => 'No memories yet';

  @override
  String get botsTeam => 'Team';

  @override
  String get botsSelf => 'Self';

  @override
  String get botsWrittenByYou => 'Written by you';

  @override
  String get botsNameRequired => 'Enter a name';

  @override
  String get botsRoleHint => 'What it does, in one sentence';

  @override
  String get botsNewInstructionsHint => 'How it should work and what to keep in mind';

  @override
  String get botsAppearance => 'Appearance';

  @override
  String get botsCreating => 'Creating';

  @override
  String get botsGroupNameOptional => 'Group name (optional)';

  @override
  String botsMembersSelected(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Members · $count selected',
      one: 'Members · 1 selected',
    );
    return '$_temp0';
  }

  @override
  String get botsPickTwoBots => 'Pick at least two bots';

  @override
  String get botsFullText => 'Full text';

  @override
  String botsTextPartial(String count) {
    return 'Showing the first $count characters';
  }

  @override
  String get botsTextCompletenessUnknown => 'Couldn’t confirm this is the complete text';

  @override
  String get botsRoomGone => 'This group chat is gone';

  @override
  String botsNamedSpeaking(String name) {
    return '$name is speaking';
  }

  @override
  String botsNamedActivity(String name, String activity) {
    return '$name: $activity';
  }

  @override
  String get botsWorking => 'Working';

  @override
  String get botsDiscussing => 'Discussing';

  @override
  String get botsTyping => 'Typing';

  @override
  String get botsGroupComposerHint => 'Message everyone…';

  @override
  String get botsDecline => 'Decline';

  @override
  String get botsAllowOnce => 'Allow once';

  @override
  String get botsPrivateChat => 'Chat privately';

  @override
  String get botsSetAdmin => 'Make admin';

  @override
  String get botsRemoveMember => 'Remove from group';

  @override
  String get botsDeleteRoomBody => 'The group’s records stay. Its memories move to the archive.';

  @override
  String botsNamedAdmin(String name) {
    return 'Admin $name';
  }

  @override
  String botsRoomWorkingCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count working', one: '1 working');
    return '$_temp0';
  }

  @override
  String botsMembersCountTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Members · $count', one: 'Members · 1');
    return '$_temp0';
  }

  @override
  String get botsStopMember => 'Stop';

  @override
  String get botsAddMember => 'Add members';

  @override
  String get botsWhoAnswers => 'Who answers first';

  @override
  String get botsAdminFirst => 'Admin first';

  @override
  String get botsEveryoneInTurn => 'Take turns';

  @override
  String get botsGroupName => 'Group name';

  @override
  String get botsGroupNotice => 'Group notice';

  @override
  String get botsGroupNoticeHint => 'Every member sees this before speaking';

  @override
  String get botsDeleteGroup => 'Delete group';

  @override
  String get botsDiscardTitle => 'Discard changes?';

  @override
  String get botsKeepEditing => 'Keep editing';

  @override
  String get botsDiscard => 'Discard';

  @override
  String get botsProgress => 'Progress';

  @override
  String get botsGlyphRun => 'Run';

  @override
  String get botsGlyphJobOutput => 'List background jobs';

  @override
  String get botsGlyphJobs => 'Background jobs';

  @override
  String get botsGlyphStopJob => 'Stop background job';

  @override
  String get botsGlyphRead => 'Read';

  @override
  String get botsGlyphImage => 'View image';

  @override
  String get botsGlyphDeliver => 'Present files';

  @override
  String get botsGlyphWrite => 'Write';

  @override
  String get botsGlyphSearch => 'Search';

  @override
  String get botsGlyphFindFiles => 'Find files';

  @override
  String get botsGlyphOpenWeb => 'Open webpage';

  @override
  String get botsGlyphMessageAgent => 'Message subagent';

  @override
  String get botsGlyphInterruptAgent => 'Interrupt subagent';

  @override
  String get botsGlyphListModels => 'List subagent models';

  @override
  String get botsGlyphWorkflow => 'Workflow';

  @override
  String get botsGlyphLoop => 'Loop task';

  @override
  String get botsGlyphSkill => 'Use skill';

  @override
  String get botsGlyphTodo => 'Update to-dos';

  @override
  String get botsGlyphSetGoal => 'Set goal';

  @override
  String get botsGlyphViewGoal => 'View goal';

  @override
  String get botsGlyphUpdateGoal => 'Update goal';

  @override
  String get botsGlyphAsk => 'Ask question';

  @override
  String get botsCommunityEmpty => 'Nothing here yet';

  @override
  String get botsCommunityGroups => 'Chat groups';

  @override
  String get botsCommunity => 'Community';

  @override
  String get botsForum => 'Forum';

  @override
  String get botsForumSubtitle => 'Ask, share, connect';

  @override
  String get botsProjectHome => 'DSH Go project home';

  @override
  String get botsOpenSource => 'Open-source project';

  @override
  String get botsPluginCatalogFailed => 'Couldn’t open the plugin catalog';

  @override
  String get botsTapRetry => 'Tap to retry';

  @override
  String get botsFeaturedPlugins => 'Featured plugins';

  @override
  String botsPluginSource(String source) {
    return 'Plugin info from $source';
  }

  @override
  String get botsPromptIdeas => 'Try this';

  @override
  String get botsUpdates => 'What’s new';

  @override
  String get botsLink => 'link';

  @override
  String botsLinkOpenFailed(String host) {
    return 'Couldn’t open $host';
  }

  @override
  String botsYearMonth(int year, String month) {
    String _temp0 = intl.Intl.selectLogic(month, {
      '1': 'Jan',
      '2': 'Feb',
      '3': 'Mar',
      '4': 'Apr',
      '5': 'May',
      '6': 'Jun',
      '7': 'Jul',
      '8': 'Aug',
      '9': 'Sep',
      '10': 'Oct',
      '11': 'Nov',
      '12': 'Dec',
      'other': '$month',
    });
    return '$_temp0 $year';
  }

  @override
  String get botsCopyGroupNumber => 'Copy group number';

  @override
  String botsQrCodeLabel(String title) {
    return '$title QR code';
  }

  @override
  String get botsFiles => 'Files';

  @override
  String get botsEmptyCell => '(empty)';

  @override
  String botsYesterdayTime(String time) {
    return 'Yesterday $time';
  }

  @override
  String get botsOutsideWorkspace => 'Outside the workspace';

  @override
  String get botsNotFolder => 'This isn’t a folder';

  @override
  String get botsChatNotFound => 'Chat not found';

  @override
  String get botsBrowseUnsupported => 'This connection doesn’t support file browsing';

  @override
  String get botsWorkspace => 'Workspace';

  @override
  String get botsSearchFiles => 'Search files';

  @override
  String get botsGoUp => 'Go up';

  @override
  String get botsEmptyFolder => 'Empty folder';

  @override
  String botsFileCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count files', one: '1 file');
    return '$_temp0';
  }

  @override
  String botsTruncatedItems(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Only the first $count items are shown',
      one: 'Only the first item is shown',
    );
    return '$_temp0';
  }

  @override
  String get botsMoreActions => 'More actions';

  @override
  String get botsSearchFailed => 'Couldn’t search';

  @override
  String get botsNoResults => 'No results';

  @override
  String get botsCopyPath => 'Copy path';

  @override
  String get botsPetOutsideApp => 'Show outside the app';

  @override
  String get botsPetNotAuthorized => 'Not allowed';

  @override
  String get botsPetDisplayWhen => 'When to show';

  @override
  String get botsPetWhenActive => 'When active';

  @override
  String get botsPetAlways => 'Always';

  @override
  String get botsPetFadeIdle => 'Fade when idle';

  @override
  String get botsPetFadeIdleHint => 'With nothing going on, the pet and your companion fade back a little';

  @override
  String get botsPetOverlayShows => 'Show in the floating window';

  @override
  String get botsPetOverlayPixel => 'Pixel pet';

  @override
  String get botsPetOverlayCompanion => 'Room companion';

  @override
  String botsPetOverlayCompanionNamed(String name) {
    return '$name from the Room';
  }

  @override
  String get botsPetOverlayNoPack => 'Invite a character in the Companion Room first';

  @override
  String get botsPetOverlayPackBroken => 'The character pack is incomplete. Import it again in the Companion Room';

  @override
  String get botsPetOverlayUnavailable => 'This phone can\'t show your companion right now';

  @override
  String get botsPetOverlayCompanionHint =>
      'Tap to play with her, tap twice to open the chat. Uses more battery than the pixel pet. It stops when the screen is off or the window is hidden';

  @override
  String get botsPetOverlayLoading => 'Bringing your companion out…';

  @override
  String get botsPetOverlayFallback => 'Your companion couldn\'t come out. The pixel pet is filling in';

  @override
  String get botsPetOverlayFraming => 'Framing';

  @override
  String get botsPetOverlayFramingFull => 'Full body';

  @override
  String get botsPetOverlayFramingHalf => 'Half body';

  @override
  String get botsPetOverlayFramingHint => 'Changing the framing reloads the character';

  @override
  String get botsPetSwitchDisabled => 'Switch disabled';

  @override
  String get botsPetRestrictedSettings => 'Allow restricted settings';

  @override
  String get botsPetHiddenToday => 'Hidden for today';

  @override
  String get botsPetRestore => 'Restore';

  @override
  String get botsPetChange => 'Change pet';

  @override
  String get botsPetHideHour => 'Hide for 1 hour';

  @override
  String get botsPetSettings => 'Pet settings';

  @override
  String get botsPetDeepy => 'Deepy';

  @override
  String get botsPetWhaleGirl => 'Whale girl';

  @override
  String get botsPetPinkFish => 'Pink fish';

  @override
  String get botsPetNone => 'None';

  @override
  String get botsPets => 'Pets';

  @override
  String get botsPetSource => 'From DSH-TUI';

  @override
  String get botsPetImport => 'Import';

  @override
  String get botsPetImportHint =>
      'Bring your own pixel pet: a zip with pack.json and PNG frame sheets; the format is in docs/design/pets.md in the repository. Long-press an imported pet to delete it.';

  @override
  String get botsPetMake => 'Make a pet with AI';

  @override
  String get botsPetMakeSubtitle => 'Turn GIFs, stickers or a theme into a pet pack';

  @override
  String botsPetImportDone(String name) {
    return '$name is here';
  }

  @override
  String botsPetCodexTitle(String name) {
    return '$name was converted from a Codex pet';
  }

  @override
  String get botsPetCodexBody => 'Most of it carries over as it was. A few things differ:';

  @override
  String get botsPetCodexOk => 'Got it';

  @override
  String get botsPetCodexLoops =>
      'Motions loop until the state changes, instead of settling back to idle after a few rounds as in Codex';

  @override
  String get botsPetCodexRoamLeft => 'Walking left mirrors the walking-right row';

  @override
  String get botsPetCodexDrag => 'Dragging always uses the facing-right row';

  @override
  String get botsPetCodexSleep => 'Sleeping shows the first idle frame';

  @override
  String get botsPetCodexLook => 'The look-in-each-direction cells are not used';

  @override
  String get botsPetCodexWebp => 'The WebP sheet was converted to PNG';

  @override
  String get botsPetCodexCustomTracks => 'Custom motion rows are not tied to any state';

  @override
  String get botsPetCodexFps => 'Frame rates were rounded to whole milliseconds';

  @override
  String get botsPetCodexOneShot => 'Where a play-once motion returns to is decided by DSH';

  @override
  String get botsPetCodexMissingAuthor => 'The pack names no author';

  @override
  String get botsPetCodexMissingLicense => 'The pack names no license';

  @override
  String get botsPetCodexMissingSource => 'The pack names no source';

  @override
  String botsPetImportReplaced(String name) {
    return '$name was updated';
  }

  @override
  String get botsPetImportNotZip => 'That isn\'t a zip file';

  @override
  String get botsPetImportNoPack => 'There\'s no pack.json in the zip';

  @override
  String botsPetImportBadPack(String detail) {
    return 'pack.json has a problem: $detail';
  }

  @override
  String botsPetImportMissingSheet(String name) {
    return 'The zip is missing the sheet $name';
  }

  @override
  String botsPetImportBadSheet(String name) {
    return 'A sheet isn\'t right: $name (a complete PNG, at most 4096 pixels a side, every frame inside it)';
  }

  @override
  String get botsPetImportTooLarge => 'This pet pack is too big';

  @override
  String get botsPetImportStorage => 'Couldn\'t save it on the phone. Try again';

  @override
  String botsPetRemoveTitle(String name) {
    return 'Delete $name?';
  }

  @override
  String get botsPetRemoveBody => 'You can import it again later.';

  @override
  String botsPetRemoveFailed(String name) {
    return 'Couldn\'t delete $name. Try again';
  }

  @override
  String get botsPetSize => 'Size';

  @override
  String get botsPetCustomSize => 'Custom size';

  @override
  String get botsPetQuiet => 'Quiet mode';

  @override
  String get botsPetQuietSubtitle => 'Animations only, no bubbles';

  @override
  String get botsPetShowNow => 'Show now';

  @override
  String botsPetHiddenUntil(String time) {
    return 'Hidden until $time';
  }

  @override
  String get botsKeyEsc => 'Send Esc';

  @override
  String get botsKeyTab => 'Send Tab';

  @override
  String get botsKeyLeft => 'Left';

  @override
  String get botsKeyUp => 'Up';

  @override
  String get botsKeyDown => 'Down';

  @override
  String get botsKeyRight => 'Right';

  @override
  String get botsKeyPipe => 'Pipe';

  @override
  String get botsKeyTilde => 'Tilde';

  @override
  String get botsKeySlash => 'Slash';

  @override
  String get botsKeyDash => 'Hyphen';

  @override
  String get botsTerminal => 'Terminal';

  @override
  String get botsTerminalShowKeyboard => 'Show keyboard';

  @override
  String get botsTerminalRename => 'Rename terminal';

  @override
  String get botsTerminalName => 'Terminal name';

  @override
  String get botsTerminalRenameFailed => 'Couldn’t rename';

  @override
  String botsTerminalCloseNamed(String title) {
    return 'Close “$title”?';
  }

  @override
  String get botsTerminalCloseBody => 'Processes inside will end';

  @override
  String get botsTerminalUnsupported => 'Terminal isn’t available on this connection';

  @override
  String get botsTerminalSupportedHosts => 'Available on this phone, an SSH host or a Remote computer';

  @override
  String get botsTerminalOpening => 'Opening terminal…';

  @override
  String get botsTerminalNone => 'No open terminals';

  @override
  String get botsTerminalNew => 'New terminal';

  @override
  String get botsTerminalClose => 'Close terminal';

  @override
  String get botsTerminalChooseShell => 'Choose shell';

  @override
  String get botsTerminalShellFailed => 'Couldn’t load shells';

  @override
  String get botsTerminalReading => 'Reading…';

  @override
  String get botsTerminalDefaultShell => 'Default shell';

  @override
  String get botsTerminalOtherDevice => 'Another device is typing';

  @override
  String get botsTerminalTakeOver => 'Take over';

  @override
  String get botsTerminalStarting => 'Starting…';

  @override
  String get botsTerminalConnecting => 'Connecting…';

  @override
  String get botsTerminalDisconnected => 'Disconnected';

  @override
  String get botsTerminalReconnect => 'Reconnect';

  @override
  String get botsTerminalEnded => 'Ended';

  @override
  String botsTerminalExitCode(int code) {
    return 'Ended · Exit code $code';
  }

  @override
  String get botsTerminalGone => 'This terminal is gone';

  @override
  String get botsTerminalLimit => 'Close unused terminals first';

  @override
  String get botsToolWorkingRun => 'Running commands';

  @override
  String botsToolApprovalRun(String name) {
    return '$name wants to run commands';
  }

  @override
  String get botsToolWorkingRead => 'Viewing files';

  @override
  String botsToolApprovalRead(String name) {
    return '$name wants to view files';
  }

  @override
  String get botsToolWorkingEdit => 'Editing files';

  @override
  String botsToolApprovalEdit(String name) {
    return '$name wants to edit files';
  }

  @override
  String get botsToolWorkingSearch => 'Searching the web';

  @override
  String botsToolApprovalSearch(String name) {
    return '$name wants to search the web';
  }

  @override
  String get botsToolWorkingBrowse => 'Browsing the web';

  @override
  String botsToolApprovalBrowse(String name) {
    return '$name wants to browse the web';
  }

  @override
  String get botsToolWorkingMessage => 'Contacting other bots';

  @override
  String botsToolApprovalMessage(String name) {
    return '$name wants to contact other bots';
  }

  @override
  String get botsToolWorkingGroup => 'Chatting with the group';

  @override
  String botsToolApprovalGroup(String name) {
    return '$name wants to chat with the group';
  }

  @override
  String get botsToolWorkingMemory => 'Organizing memories';

  @override
  String botsToolApprovalMemory(String name) {
    return '$name wants to organize memories';
  }

  @override
  String get botsToolWorkingRecall => 'Looking through records';

  @override
  String botsToolApprovalRecall(String name) {
    return '$name wants to look through records';
  }

  @override
  String get botsToolWorkingTeam => 'Organizing the team';

  @override
  String botsToolApprovalTeam(String name) {
    return '$name wants to organize the team';
  }

  @override
  String get botsToolWorkingAsk => 'Preparing to ask you';

  @override
  String botsToolApprovalAsk(String name) {
    return '$name wants to ask you something';
  }

  @override
  String get botsToolWorkingWork => 'Working';

  @override
  String botsToolApprovalWork(String name) {
    return '$name wants to work';
  }

  @override
  String get botsEveryone => 'Everyone';

  @override
  String get botsActivelyRunning => 'Running';

  @override
  String get botsListSeparator => ', ';

  @override
  String get botsNameSeparator => ', ';

  @override
  String get botsGlyphSubagent => 'Subagent';

  @override
  String get botsGlyphWebSearch => 'Web search';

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
  String get botsEffortXhigh => 'Extra high';

  @override
  String get botsRelayLimit => 'Bot relay limit';

  @override
  String get botsRelayLimitHint =>
      'Pause after this many Bot-to-Bot calls since your last message. Enter a whole number from 1 to 200, or leave empty for the default.';

  @override
  String botsRelayLimitDefault(int count) {
    return 'Default: $count';
  }

  @override
  String get botsRelayLimitInvalid => 'Enter a whole number from 1 to 200.';

  @override
  String get botsRelayLimitRestore => 'Restore default';

  @override
  String get botsRelayLimitConnectionChanged => 'The connection changed. Close this sheet and open it again.';

  @override
  String get botsMobileUnsupportedTitle => 'DS Bot isn\'t on mobile yet';

  @override
  String get botsMobileApiRequired => 'Use it in DSH Web for now';

  @override
  String get botsMobileApiMissing => 'Not on mobile yet. Use it in DSH Web for now';

  @override
  String get botsCreationConnectionChanged => 'The connection changed. Reopen this form to create on the current host.';

  @override
  String get botsTeamModeOff => 'Team mode is off for this conversation';

  @override
  String get botsTeamModeHint =>
      'With it on, the lead agent can bring in teammates to split the work, all sharing one task board.';

  @override
  String get botsTeamModeKept => 'Earlier teammates and tasks are still here.';

  @override
  String get botsTeamModeOn => 'Turn on team mode';

  @override
  String get botsTeamModeTurnOff => 'Turn off team mode';

  @override
  String get botsTeamModeOffDone => 'Team mode is off. Teammates and tasks are kept';

  @override
  String get botsTeamModeFailed => 'That didn’t switch. Try again';

  @override
  String get botsTeamModeUnsupported => 'This connection can\'t switch team mode yet';

  @override
  String get brandXiaomi => 'Xiaomi / Redmi';

  @override
  String get brandHuawei => 'Huawei';

  @override
  String get brandHonor => 'Honor';

  @override
  String get brandOppo => 'OPPO / OnePlus / realme';

  @override
  String get brandSamsung => 'Samsung';

  @override
  String get brandVivoOs => 'vivo / iQOO (OriginOS)';

  @override
  String get brandXiaomiOs => 'Xiaomi / Redmi (HyperOS, MIUI)';

  @override
  String get brandHuaweiOs => 'Huawei / Honor (HarmonyOS, MagicOS)';

  @override
  String get brandOppoOs => 'OPPO / OnePlus / realme (ColorOS)';

  @override
  String get brandSamsungOs => 'Samsung (One UI)';

  @override
  String get brandZhihu => 'Zhihu';

  @override
  String get catalogCurrentChat => 'Current chat';

  @override
  String get catalogChatDetails => 'Chat details';

  @override
  String get catalogChatDetailsSummary => 'Trajectory, changes and progress';

  @override
  String get catalogArtifacts => 'Output files';

  @override
  String get catalogArtifactsSummary => 'Preview, share and save';

  @override
  String get catalogFiles => 'Files';

  @override
  String get catalogFilesSummary => 'Browse and preview';

  @override
  String get catalogTerminal => 'Terminal';

  @override
  String get catalogTerminalSummary => 'Workspace terminal';

  @override
  String get catalogExport => 'Export chat log';

  @override
  String get catalogExportSummary => 'Save as ZIP';

  @override
  String get catalogJobs => 'Background jobs';

  @override
  String get catalogJobsSummary => 'View output or stop jobs';

  @override
  String get catalogPlanGoal => 'Plan and goal';

  @override
  String get catalogPlanGoalSummary => 'Goals, plans and to-dos';

  @override
  String get catalogSkills => 'Skills';

  @override
  String get catalogSkillsSummary => 'Use skills in chats';

  @override
  String get catalogSubagents => 'Subagents';

  @override
  String get catalogSubagentsSummary => 'Lineage and status; tap to chat';

  @override
  String get catalogReference => 'Reference files and chats';

  @override
  String get catalogReferenceSummary => 'Use @ in the composer';

  @override
  String get catalogAutomationSection => 'Automation';

  @override
  String get catalogSchedules => 'Automations';

  @override
  String get catalogSchedulesSummary => 'Scheduled and recurring tasks';

  @override
  String get catalogAgentModelsSection => 'Agents and models';

  @override
  String get catalogPermission => 'Permissions';

  @override
  String get catalogPermissionSummary => 'Choose when to ask for approval';

  @override
  String get catalogAgentPresets => 'Agent presets';

  @override
  String get catalogAgentPresetsSummary => 'How new chats work';

  @override
  String get catalogModels => 'Models';

  @override
  String get catalogModelsSummary => 'Subscriptions and custom providers';

  @override
  String get catalogSubagentSettings => 'Subagent settings';

  @override
  String get catalogSubagentSettingsSummary => 'Depth, parallelism and models';

  @override
  String get catalogAgentLoop => 'Agent loop';

  @override
  String get catalogAgentLoopSummary => 'Parallel tool call limit';

  @override
  String get catalogShellSettings => 'Command execution';

  @override
  String get catalogShellSettingsSummary => 'Timeouts and output limits';

  @override
  String get catalogWebSearch => 'Web search';

  @override
  String get catalogWebSearchSummary => 'Search service and budget';

  @override
  String get catalogPlugins => 'Plugins';

  @override
  String get catalogPluginsSummary => 'Installed plugins and markets';

  @override
  String get catalogPluginInventory => 'Plugin inventory';

  @override
  String get catalogPluginInventorySummary => 'All loaded plugins';

  @override
  String get catalogCordisSummary => 'Dynamic panels from plugins';

  @override
  String get catalogAgentTeam => 'Agent team';

  @override
  String get catalogAgentTeamSummary => 'Members, task board and messages';

  @override
  String get catalogCotTranslation => 'Translate thinking';

  @override
  String get catalogCotTranslationSummary => 'Expand thinking, then tap “Translate”';

  @override
  String get catalogVoiceInput => 'Voice input';

  @override
  String get catalogVoiceInputSummary => 'Microphone in the composer';

  @override
  String get catalogCommunitySharingSection => 'Community and sharing';

  @override
  String get catalogForum => 'Forum';

  @override
  String get catalogForumSummary => 'Ask, share and meet others';

  @override
  String get catalogCommunity => 'Community';

  @override
  String get catalogCommunitySummary => 'Highlights and group chats';

  @override
  String get catalogBotSummary => 'Bot teams and group chats';

  @override
  String get catalogShareProfile => 'Share configuration';

  @override
  String get catalogShareProfileSummary => 'Plugins, settings and skills';

  @override
  String get catalogHostsSettingsSection => 'Hosts and settings';

  @override
  String get catalogSearch => 'Search chats';

  @override
  String get catalogSearchSummary => 'Find by title or content';

  @override
  String get catalogNotifications => 'Notifications';

  @override
  String get catalogNotificationsSummary => 'Completion and approval alerts';

  @override
  String get catalogWorkspaces => 'Workspaces';

  @override
  String get catalogWorkspacesSummary => 'Add and switch folders';

  @override
  String get catalogGeneral => 'General';

  @override
  String get catalogGeneralSummary => 'Display, sending and log uploads';

  @override
  String get catalogAccount => 'Account';

  @override
  String get catalogAccountSummary => 'Sign in, balance and top-ups';

  @override
  String get catalogRemoteSummary => 'Connect to a computer or server';

  @override
  String get catalogPhoneControl => 'Phone control';

  @override
  String get catalogPhoneControlSummary => 'See your screen and tap for you';

  @override
  String get catalogEngine => 'Local engine';

  @override
  String get catalogEngineSummary => 'Engine status and logs on this phone';

  @override
  String get catalogDiagnostics => 'Diagnostics';

  @override
  String get catalogDiagnosticsSummary => 'Export diagnostics bundle';

  @override
  String get catalogWebSummary => 'Official DSH interface';

  @override
  String get catalogPluginPanel => 'Plugin panel';

  @override
  String get catalogHostPluginMissing => 'This host doesn’t have this plugin';

  @override
  String get catalogAllFeatures => 'All features';

  @override
  String get catalogAllFeaturesSubtitle => 'DSH Web features, all here';

  @override
  String get catalogOpenChatFirst => 'Open a chat first';

  @override
  String get catalogNoOpenChat => 'No chat open';

  @override
  String get catalogOpenChat => 'Currently open chat';

  @override
  String get catalogOpenOrCreateChat => 'Open or start a chat first';

  @override
  String get catalogCordisHostClient => 'Backend and interface';

  @override
  String get catalogCordisHostOnly => 'Backend only';

  @override
  String get catalogCordisClientOnly => 'Interface only';

  @override
  String get catalogCordisPluginGone => 'This plugin is gone';

  @override
  String get catalogCordisStopFailed => 'Couldn’t stop';

  @override
  String get catalogCordisRemoveOne => 'This will stop and delete it.';

  @override
  String get catalogCordisRemove => 'Remove';

  @override
  String get catalogCordisRemoved => 'Removed';

  @override
  String get catalogCordisRemoveFailed => 'Couldn’t remove';

  @override
  String get catalogCordisChat => 'Chat';

  @override
  String get catalogCordisMakeup => 'Components';

  @override
  String get catalogCordisStopping => 'Stopping…';

  @override
  String get catalogCordisRemoving => 'Removing…';

  @override
  String get catalogSeatGone => 'Plugin no longer available';

  @override
  String catalogCordisRemoveTitle(String name) {
    return 'Remove “$name”?';
  }

  @override
  String catalogCordisRemoveVersions(int versions) {
    String _temp0 = intl.Intl.pluralLogic(
      versions,
      locale: localeName,
      other: 'This will stop it and delete all $versions versions.',
      one: 'This will stop it and delete 1 version.',
    );
    return '$_temp0';
  }

  @override
  String catalogCordisVersionCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count versions', one: '1 version');
    return '$_temp0';
  }

  @override
  String get catalogToolsSection => 'Tools';

  @override
  String get catalogAllSettings => 'All settings';

  @override
  String get diagnosticsForAi => 'Let the AI read diagnostics';

  @override
  String get diagnosticsForAiHint => 'Write the snapshot where the engine can read it';

  @override
  String get diagnosticsForAiDone => 'Written — ask the AI to \"check the diagnostics\"';

  @override
  String get diagnosticsForAiFailed => 'Not written: the local runtime is not installed';

  @override
  String get chatBackgroundTaskNotice => 'Background task notice';

  @override
  String get chatBackgroundTaskMessage => 'Background task message';

  @override
  String chatHeaderJobs(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count background jobs',
      one: '1 background job',
    );
    return '$_temp0';
  }

  @override
  String get chatDeclineQuestion => 'Skip';

  @override
  String get chatChats => 'Chats';

  @override
  String get chatViewChatDetails => 'View chat details';

  @override
  String get chatUnsent => 'Not sent';

  @override
  String get chatFailedSubmission => 'Failed · Input kept';

  @override
  String get chatEditFailedSubmission => 'Edit and resend';

  @override
  String get chatErrReasoningEffortUnsupported =>
      'This model does not support the selected reasoning effort. Change the effort or model.';

  @override
  String get chatSteerNextStep => 'Steer · Next step';

  @override
  String get chatQueuedAfterTurn => 'Queued · Next turn';

  @override
  String get chatSteering => 'Steering';

  @override
  String get chatQueued => 'Queued';

  @override
  String get chatStoppingTurn => 'Stopping this turn';

  @override
  String get chatSending => 'Sending';

  @override
  String get chatSendNow => 'Send now';

  @override
  String get chatSwitchToSteer => 'Steer instead';

  @override
  String get chatWithdraw => 'Undo';

  @override
  String get chatContinuedInNewChat => 'Continued in a new chat';

  @override
  String get chatReadOriginalImageFailed => 'Couldn’t read the original image. Try again.';

  @override
  String get chatRegenerateFailed => 'Couldn’t regenerate';

  @override
  String get chatRegeneratedInNewChat => 'Regenerating reply';

  @override
  String get chatRegenerateQueueUnknown =>
      'Couldn’t check the new chat for carried-over queued messages, so your prompt is back in the box to send when ready';

  @override
  String get chatOpenedInNewChatReattach => 'Sending saves a new version. Add attachments again.';

  @override
  String get chatOpenedInNewChat => 'Editing. Send to save a new version.';

  @override
  String chatForkQueuedLeft(String message, int left) {
    String _temp0 = intl.Intl.pluralLogic(
      left,
      locale: localeName,
      other: '$message ($left queued messages stayed behind)',
      one: '$message (1 queued message stayed behind)',
    );
    return '$_temp0';
  }

  @override
  String get chatReturnToOriginal => 'Back to original chat';

  @override
  String chatWaitingCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items need approval',
      one: '1 item needs approval',
    );
    return '$_temp0';
  }

  @override
  String chatWaitingBackToBottom(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items need approval, back to bottom',
      one: '1 item needs approval, back to bottom',
    );
    return '$_temp0';
  }

  @override
  String get chatBackToBottom => 'Back to bottom';

  @override
  String get chatCreateFailed => 'Couldn’t create chat';

  @override
  String chatPresetFallback(String missing, String used) {
    return 'Preset “$missing” isn’t loaded, so this chat starts in “$used”';
  }

  @override
  String chatPresetFallbackNoDefault(String used) {
    return 'No default preset is set, so this chat starts in “$used”';
  }

  @override
  String get chatSendMode => 'Send mode';

  @override
  String get chatSteer => 'Steer';

  @override
  String get chatSteerHint => 'The AI sees it next step, without interrupting';

  @override
  String get chatInterruptAndSend => 'Interrupt and send';

  @override
  String get chatInterruptHint => 'Stop the current task and handle this first';

  @override
  String get chatQueue => 'Queue';

  @override
  String get chatQueueHint => 'Send after this turn';

  @override
  String get chatWithdrawnEditable => 'Undone. Edit and send again.';

  @override
  String get chatWithdrawn => 'Undone';

  @override
  String chatAttachmentLimit(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Up to $count attachments per message',
      one: 'Up to 1 attachment per message',
    );
    return '$_temp0';
  }

  @override
  String get chatAttachmentPermission => 'Permission needed — enable it in system settings.';

  @override
  String get chatOpenAttachmentFailed => 'Couldn’t open attachment';

  @override
  String get chatReadFailed => 'Couldn’t read';

  @override
  String get chatReadImageFailed => 'Couldn’t read image';

  @override
  String get chatOpenChatFirst => 'Open a chat first';

  @override
  String get chatTurnCompleted => 'This turn is complete';

  @override
  String get chatTurnError => 'Something went wrong this turn';

  @override
  String get chatAnswerHint => 'Type your answer…';

  @override
  String get chatAnswerMode => 'Send text as an answer';

  @override
  String get chatMessageMode => 'Send a new message';

  @override
  String get chatQuestionAnswered => 'Answered';

  @override
  String get chatStarting => 'Starting';

  @override
  String get chatConnecting => 'Connecting';

  @override
  String get chatDisconnected => 'Disconnected';

  @override
  String get chatReconnecting => 'Reconnecting';

  @override
  String get chatGenerating => 'Generating';

  @override
  String get chatGoToSettings => 'Open settings';

  @override
  String get chatListeningEllipsis => 'Listening…';

  @override
  String get chatTranscribingEllipsis => 'Transcribing…';

  @override
  String get chatConnectToSend => 'Connect to the engine to send';

  @override
  String get chatGeneratingSteerHint => 'Generating · Type to steer';

  @override
  String get chatComposerHint => 'Message DSH…';

  @override
  String get chatStopGenerating => 'Stop generating';

  @override
  String get chatVoiceInput => 'Voice input';

  @override
  String get chatStopVoiceInput => 'Stop voice input';

  @override
  String get chatGoal => 'Goal';

  @override
  String get chatGoalActions => 'Goal actions';

  @override
  String get chatGoalBlocked => 'Blocked';

  @override
  String chatGoalRoundLimit(int rounds, int max) {
    return 'Round $rounds / $max';
  }

  @override
  String chatGoalRound(int rounds) {
    return 'Round $rounds';
  }

  @override
  String get chatEditGoal => 'Edit goal';

  @override
  String get chatPauseGoal => 'Pause';

  @override
  String get chatPauseGoalHint => 'Pause automatic progress';

  @override
  String get chatResumeGoal => 'Resume';

  @override
  String get chatResumeGoalHint => 'Resume automatic progress';

  @override
  String get chatClearGoal => 'Clear goal';

  @override
  String get chatGoalHint => 'What do you want to get done?';

  @override
  String get chatClearGoalTitle => 'Clear goal?';

  @override
  String chatTodoCurrent(String content) {
    return 'Working on: $content';
  }

  @override
  String chatTodoNext(String content) {
    return 'Next: $content';
  }

  @override
  String get chatTodoAllDone => 'All done';

  @override
  String chatTodoSemantics(String count, String label) {
    return 'To-do $count, $label';
  }

  @override
  String get chatCollapseTodos => 'Collapse list';

  @override
  String get chatExpandTodos => 'Expand list';

  @override
  String chatDockFolded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count status bars stacked',
      one: '1 status bar stacked',
    );
    return '$_temp0';
  }

  @override
  String get chatDockSpread => 'Expand';

  @override
  String get chatDockFold => 'Fold the status bars';

  @override
  String get chatDockNext => 'Next card';

  @override
  String get chatDockPrevious => 'Previous card';

  @override
  String get chatTodoNotStarted => 'Not started';

  @override
  String get chatFile => 'File';

  @override
  String get chatFolder => 'Folder';

  @override
  String get chatChat => 'Chat';

  @override
  String get chatSubagent => 'Subagent';

  @override
  String get chatRecent => 'Recent';

  @override
  String get chatMentionSearching => 'Searching…';

  @override
  String get chatMentionNoFiles => 'No matching files';

  @override
  String get chatMentionNoMatches => 'No matching files or chats';

  @override
  String get chatQuote => 'Quote';

  @override
  String get chatOpenFolder => 'Open folder';

  @override
  String get chatJustNow => 'Just now';

  @override
  String chatMentionAgeMinutes(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count min', one: '1 min');
    return '$_temp0';
  }

  @override
  String chatMentionAgeHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count h', one: '1 h');
    return '$_temp0';
  }

  @override
  String chatMentionAgeDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count days', one: '1 day');
    return '$_temp0';
  }

  @override
  String chatMentionAgeMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count months', one: '1 month');
    return '$_temp0';
  }

  @override
  String chatMentionAgeYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count years', one: '1 year');
    return '$_temp0';
  }

  @override
  String get chatMermaidChart => 'Mermaid chart';

  @override
  String get chatPreview => 'Preview';

  @override
  String get chatUnwrapLines => 'Unwrap lines';

  @override
  String get chatWrapLines => 'Wrap lines';

  @override
  String get chatAlertNote => 'Note';

  @override
  String get chatAlertTip => 'Tip';

  @override
  String get chatAlertImportant => 'Important';

  @override
  String get chatAlertWarning => 'Warning';

  @override
  String get chatAlertCaution => 'Caution';

  @override
  String get chatImage => 'Image';

  @override
  String get chatImageNotFound => 'Image not found';

  @override
  String get chatImageOffline => 'Not connected to DSH';

  @override
  String get chatImageTooLarge => 'Image too large';

  @override
  String get chatImageReadFailed => 'Can’t read file';

  @override
  String get chatImageDisplayFailed => 'Can’t display';

  @override
  String get chatImageTapToView => 'Tap to view';

  @override
  String get chatImageTapToRetry => 'Tap to retry';

  @override
  String get chatImageUnsupportedAddress => 'Unsupported address';

  @override
  String get chatMermaidNeedsNetwork => 'Needs internet';

  @override
  String get chatMermaidSyntaxError => 'Invalid chart syntax';

  @override
  String get chatChartPreview => 'Chart preview';

  @override
  String get chatCopyCode => 'Copy code';

  @override
  String get chatChartClosed => 'Chart closed';

  @override
  String get chatVoiceMicrophoneFailed => 'Couldn’t open microphone';

  @override
  String get chatVoicePermissionOff => 'Microphone access is off';

  @override
  String get chatVoicePermissionNeeded => 'Voice input needs microphone access';

  @override
  String get chatVoiceUnavailable => 'Speech recognition isn’t available on this phone';

  @override
  String get chatVoiceNotHeard => 'Didn’t catch that. Try again.';

  @override
  String get chatVoiceTranscriptionFailed => 'Couldn’t transcribe this recording';

  @override
  String get chatVoiceNetworkFailed => 'Couldn’t transcribe. Check your connection.';

  @override
  String get chatVoiceLanguageUnsupported => 'This language isn’t supported yet';

  @override
  String get chatVoiceMicrophoneBusy => 'Microphone is in use';

  @override
  String get chatVoiceBusy => 'Speech recognition is busy. Try again later.';

  @override
  String get chatVoiceRecognitionFailed => 'Speech recognition failed';

  @override
  String get chatListening => 'Listening';

  @override
  String get chatTranscribing => 'Transcribing';

  @override
  String get chatCancelVoiceInput => 'Cancel voice input';

  @override
  String get chatViewTurnTrace => 'View turn trajectory';

  @override
  String chatTokensPerSecond(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'About $count tokens/s',
      one: 'About 1 token/s',
    );
    return '$_temp0';
  }

  @override
  String get chatNoTokensStreaming => 'No text streaming';

  @override
  String chatCurrentStep(String step) {
    return 'This step $step';
  }

  @override
  String chatTodoProgress(int done, int total) {
    return 'To-do progress $done/$total';
  }

  @override
  String chatProgress(int done, int total) {
    return 'Progress $done/$total';
  }

  @override
  String get chatApproveCommand => 'Allow this command?';

  @override
  String get chatApproveWrite => 'Allow writing this file?';

  @override
  String get chatApproveEdit => 'Allow editing this file?';

  @override
  String get chatApproveWebpage => 'Allow opening this page?';

  @override
  String get chatApproveSearch => 'Allow web search?';

  @override
  String chatApproveTool(String name) {
    return 'Allow “$name”?';
  }

  @override
  String get chatDecline => 'Decline';

  @override
  String get chatAllowOnce => 'Allow once';

  @override
  String get chatAllowForChat => 'Allow for chat';

  @override
  String get chatSaveToDownloads => 'Save to Downloads';

  @override
  String get chatCopyPath => 'Copy path';

  @override
  String get chatOpenInDefaultApp => 'Open in default app';

  @override
  String get chatDownloadsFolderHint => 'Downloads/DSH-Go folder';

  @override
  String chatSavedToDownloadsPath(String path) {
    return 'Saved to Downloads/$path';
  }

  @override
  String chatSavedToPath(String path) {
    return 'Saved to $path';
  }

  @override
  String chatDeliveredFiles(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Delivered $count files',
      one: 'Delivered 1 file',
    );
    return '$_temp0';
  }

  @override
  String chatGeneratedFiles(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Generated $count files',
      one: 'Generated 1 file',
    );
    return '$_temp0';
  }

  @override
  String chatAllFiles(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'All $count files', one: '1 file in total');
    return '$_temp0';
  }

  @override
  String get chatCollapseFileList => 'Collapse file list';

  @override
  String chatExpandAllFiles(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Expand all $count files',
      one: 'Expand 1 file',
    );
    return '$_temp0';
  }

  @override
  String get chatDownloading => 'Downloading…';

  @override
  String chatDownloadingPercent(int percent) {
    return 'Downloading… $percent%';
  }

  @override
  String get chatOpening => 'Opening…';

  @override
  String get chatSavingToDownloads => 'Saving to Downloads…';

  @override
  String get chatOpenInPhoneApp => 'Open in an app on this phone';

  @override
  String get chatMoreActions => 'More actions';

  @override
  String get chatAlreadyInDownloads => 'Already in Downloads on this phone';

  @override
  String get chatArtifactCopyPathOnly => 'This connection can’t read files. You can copy the path.';

  @override
  String get chatReplying => 'Replying';

  @override
  String get chatInterrupted => 'Interrupted';

  @override
  String get chatGallery => 'Photos';

  @override
  String get chatTakePhoto => 'Take photo';

  @override
  String get chatAddAttachment => 'Add image or file';

  @override
  String chatRemoveAttachment(String name) {
    return 'Remove “$name”';
  }

  @override
  String get chatAutoApproveCommands => 'Allow commands automatically';

  @override
  String get chatAutoApproving => 'Auto-approving';

  @override
  String chatViewMoreChanges(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'View changes, $count more files',
      one: 'View changes, 1 more file',
    );
    return '$_temp0';
  }

  @override
  String get chatViewChanges => 'View changes';

  @override
  String chatChangedFiles(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Changed $count files',
      one: 'Changed 1 file',
    );
    return '$_temp0';
  }

  @override
  String chatMoreFiles(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count more files', one: '1 more file');
    return '$_temp0';
  }

  @override
  String chatFileChangeSemantics(String path, int added, int removed) {
    String _temp0 = intl.Intl.pluralLogic(added, locale: localeName, other: '$added lines added', one: '1 line added');
    String _temp1 = intl.Intl.pluralLogic(
      removed,
      locale: localeName,
      other: '$removed lines deleted',
      one: '1 line deleted',
    );
    return '$path, $_temp0, $_temp1';
  }

  @override
  String get chatNewFileSuffix => '  New';

  @override
  String get chatPathCopied => 'Path copied';

  @override
  String chatCommandCompacted(int count, String tokens) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Compacted $count history items (~$tokens tokens)',
      one: 'Compacted 1 history item (~$tokens tokens)',
    );
    return '$_temp0';
  }

  @override
  String chatCommandPermissionChanged(String name) {
    return 'Switched to $name';
  }

  @override
  String chatCommandCurrentPermission(String name) {
    return 'Current permissions: $name';
  }

  @override
  String get chatCommandUnknownPermission => 'No such permission preset';

  @override
  String get chatCommandFeedbackRequired => 'Add feedback before sending';

  @override
  String get chatCommandFeedbackSubmitted => 'Feedback submitted';

  @override
  String get chatCommandNothingToCompact => 'Nothing to compact yet';

  @override
  String get chatCommandCompactionCancelled => 'Compaction cancelled';

  @override
  String get chatCommandCompactionRunning => 'Compacting context…';

  @override
  String get chatCommandCompactionCancelling => 'Cancelling compaction. Waiting for the host…';

  @override
  String get chatCommandCompactionUnconfirmed => 'Can’t confirm compaction status right now.';

  @override
  String get chatCommandCompactionPrevious => 'Last result unconfirmed. Check the chat first.';

  @override
  String get chatCommandCompactionCheck => 'Check status';

  @override
  String get chatCommandCompactionResume => 'Resume';

  @override
  String get chatCommandCompactionStorage => 'Couldn’t save the compaction request. Nothing was submitted.';

  @override
  String get chatCommandCompactionBusy => 'Busy. Try compacting later.';

  @override
  String get chatCommandCompactedSaveFailed => 'Compacted, but couldn’t save';

  @override
  String get chatCommandCompactUsage => '/compact takes no arguments';

  @override
  String get chatCommandHistoryChanged => 'The chat changed. Try again.';

  @override
  String get chatCommandCompactionFailed => 'Couldn’t compact. Try again.';

  @override
  String get chatCommandCompactionIncomplete => 'Compaction incomplete. Check the chat.';

  @override
  String get chatCommandPlanEnabled => 'Plan mode on';

  @override
  String get chatCommandPlanEnabling => 'Plan mode starts next step';

  @override
  String get chatCommandPlanDisabled => 'Plan mode off';

  @override
  String get chatCommandPlanDisabling => 'Plan mode ends next step';

  @override
  String get chatCommandPlanCancelled => 'Plan mode entry cancelled';

  @override
  String get chatCommandPlanInactive => 'Plan mode is off';

  @override
  String get chatCommandPlanNoAttachments => 'Can’t attach files when leaving plan mode';

  @override
  String get chatCommandNoGoal => 'No goal yet';

  @override
  String get chatCommandGoalRequired => 'Add a new goal before sending';

  @override
  String get chatCommandGoalAttachments => 'Send attachments with a goal';

  @override
  String get chatCommandGoalCleared => 'Goal cleared';

  @override
  String get chatCommandGoalInvalid => 'Can’t do that now. Check the goal.';

  @override
  String get chatCommandGoalExists => 'A goal exists. Edit or clear it first.';

  @override
  String get chatCommandGoalCreated => 'Goal set';

  @override
  String get chatCommandGoalUpdated => 'Goal updated';

  @override
  String get chatCommandGoalPaused => 'Goal paused';

  @override
  String get chatCommandGoalResumed => 'Goal resumed';

  @override
  String get chatCommandCurrentGoal => 'Current goal';

  @override
  String get chatCommandGoalBlocked => 'Needs attention';

  @override
  String chatCommandGoalSummary(String title, String objective, String status, int rounds, int max) {
    return '$title\n$objective\n$status · Round $rounds/$max';
  }

  @override
  String get chatCommandFailed => 'Command failed';

  @override
  String get chatImageStorageDenied => 'Couldn’t save. Storage access is off.';

  @override
  String get chatImageCannotSave => 'Can’t save this image';

  @override
  String get chatImageDownloadFailed => 'Couldn’t download image. Try again.';

  @override
  String get chatImageSaveFailed => 'Couldn’t save. Try again.';

  @override
  String get chatImageSavedToPhotos => 'Saved to Photos';

  @override
  String get chatShareFailed => 'Couldn’t open sharing';

  @override
  String get chatSubmit => 'Submit';

  @override
  String get chatSelectText => 'Select text';

  @override
  String get chatRegenerate => 'Regenerate';

  @override
  String get chatPreviousReplyVersion => 'Previous reply version';

  @override
  String get chatNextReplyVersion => 'Next reply version';

  @override
  String get chatBranchFromHere => 'Branch here';

  @override
  String get chatEditAndResend => 'Edit and resend';

  @override
  String get chatRegenerateHint => 'Keep the original reply and switch versions in this chat.';

  @override
  String get chatBranchHint => 'Continue in a new chat. The original stays as is.';

  @override
  String get chatEditResendHint => 'Edit in the composer, then send to add a version. Add attachments again.';

  @override
  String get chatSaveToPhotos => 'Save to Photos';

  @override
  String get chatCopyAll => 'Copy all';

  @override
  String get chatRequestRetrying => 'Request failed, retrying';

  @override
  String chatRequestRetryAttempt(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Request failed, retrying (attempt $count)',
      one: 'Request failed, retrying (attempt 1)',
    );
    return '$_temp0';
  }

  @override
  String chatRequestRetryLimit(int count, int max) {
    return 'Request failed, retrying ($count/$max)';
  }

  @override
  String chatSubscriptionExpired(String name) {
    return '$name sign-in expired';
  }

  @override
  String get chatProviderKeyMissing => 'No API key set for this provider';

  @override
  String get chatDeepSeekKeyMissing => 'No DeepSeek API key yet';

  @override
  String get chatOutputLimitReached => 'Output limit reached';

  @override
  String get chatTurnBlocked => 'This turn was blocked';

  @override
  String get chatTurnEngineRestarted => 'The engine restarted, interrupting this turn';

  @override
  String get chatSignInAgain => 'Sign in again';

  @override
  String chatQuestionsTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count questions for you',
      one: '1 question for you',
    );
    return '$_temp0';
  }

  @override
  String get chatOneQuestion => 'A question for you';

  @override
  String get chatMultipleChoices => 'Select any';

  @override
  String get chatCustomAnswer => 'Other answer';

  @override
  String get chatCustomAnswerHint => 'Type your answer';

  @override
  String chatQuoteSemantics(String text) {
    return 'Quote: $text';
  }

  @override
  String get chatRemoveQuote => 'Remove quote';

  @override
  String get chatReadOnlySubagent => 'One-shot subagent · View only';

  @override
  String get chatThinkingActive => 'Thinking';

  @override
  String get chatThinking => 'Thinking';

  @override
  String get chatTranslate => 'Translate';

  @override
  String get chatTranslationUnavailable => 'Translation unavailable';

  @override
  String get chatViewOriginal => 'View original';

  @override
  String get chatViewTranslation => 'View translation';

  @override
  String get chatTranslating => 'Translating';

  @override
  String chatToolFailures(String label, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$label, $count failed',
      one: '$label, 1 failed',
    );
    return '$_temp0';
  }

  @override
  String get chatToolNeedsApproval => 'Approval needed to run';

  @override
  String get chatCommand => 'Command';

  @override
  String chatToolLineRange(int first, int last) {
    return ' · Lines $first⁠–⁠$last';
  }

  @override
  String get chatParameters => 'Parameters';

  @override
  String get chatOutput => 'Output';

  @override
  String get chatResult => 'Result';

  @override
  String get chatError => 'Error';

  @override
  String get chatChanges => 'Changes';

  @override
  String get chatContent => 'Content';

  @override
  String get chatNoOutput => 'No output';

  @override
  String get chatSearchIncomplete => 'Some folders couldn’t be read, so results may be incomplete';

  @override
  String get chatToolDeclined => 'This tool call was declined';

  @override
  String get chatToolRunning => 'Running…';

  @override
  String get chatNoDetails => 'No details yet';

  @override
  String chatOutputHiddenLines(int count, String shown) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$shown lines hidden',
      one: '1 line hidden',
    );
    return '$_temp0';
  }

  @override
  String chatOutputHiddenChars(String count) {
    return '$count characters hidden';
  }

  @override
  String chatOutputSummary(int count, String lines, String chars) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$lines lines', one: '1 line');
    return '$_temp0 · $chars characters';
  }

  @override
  String get chatOutputViewAll => 'View all';

  @override
  String get chatOutputCopyAll => 'Copy all';

  @override
  String get chatOutputCopied => 'Copied the full text';

  @override
  String get chatOutputToEnd => 'Jump to end';

  @override
  String get chatOutputToStart => 'Back to top';

  @override
  String get chatErrApiKey => 'API key is invalid or expired';

  @override
  String get chatErrForbidden => 'Credentials unavailable or permission denied';

  @override
  String get chatErrBalance => 'Insufficient balance';

  @override
  String get chatErrAccountQuota => 'Account quota used up';

  @override
  String get chatErrRateLimit => 'Too many requests. Try again later.';

  @override
  String get chatErrContextLength => 'Chat too long. If /compact fails, try a new chat or model.';

  @override
  String get chatErrModelUnavailable => 'Model service temporarily unavailable';

  @override
  String get chatErrModelTimeout => 'Model response timed out';

  @override
  String get chatErrModelConnection => 'Couldn’t reach the model service';

  @override
  String get chatErrModelEmpty => 'The model returned no content';

  @override
  String get chatErrEngineOutdated => 'This model needs a newer engine';

  @override
  String get chatErrModelUnsupported => 'This model isn’t available';

  @override
  String get chatSwitchModel => 'Switch model';

  @override
  String get chatErrTurn => 'Something went wrong this turn';

  @override
  String chatTurnSteps(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count steps', one: '1 step');
    return '$_temp0';
  }

  @override
  String chatTurnFootnoteSemantics(String summary) {
    return 'This turn: $summary, view turn trajectory';
  }

  @override
  String chatTurnToolCalls(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count tool calls', one: '1 tool call');
    return '$_temp0';
  }

  @override
  String chatTurnMessages(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count messages', one: '1 message');
    return '$_temp0';
  }

  @override
  String chatTurnThoughts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count thinking blocks',
      one: '1 thinking block',
    );
    return '$_temp0';
  }

  @override
  String get chatMe => 'Me';

  @override
  String chatGoalSemantics(String objective) {
    return 'Goal, $objective';
  }

  @override
  String chatGoalStateSemantics(String objective, String state) {
    return 'Goal, $objective, $state';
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
  String get chatTimeline => 'Timeline';

  @override
  String chatTimelineSemantics(String title, String percent) {
    return 'Timeline: $title, $percent done';
  }

  @override
  String get chatTimelineTasks => 'Tasks';

  @override
  String get chatTimelineReports => 'Reports';

  @override
  String get chatTimelineEmpty => 'No task tree yet';

  @override
  String chatTimelineBlockedBy(String reason) {
    return 'Blocked: $reason';
  }

  @override
  String get chatTimelineUncertain => 'Still uncertain';

  @override
  String get chatTimelineForYou => 'For you to do';

  @override
  String get chatTimelineDone => 'Done';

  @override
  String get chatTimelineActive => 'In progress';

  @override
  String get chatTimelinePending => 'Not started';

  @override
  String get chatTimelineBlocked => 'Blocked';

  @override
  String chatTimelineReportMinutes(int minutes) {
    return '$minutes min';
  }

  @override
  String chatTimelineReportHours(int hours) {
    String _temp0 = intl.Intl.pluralLogic(hours, locale: localeName, other: '$hours hours', one: '1 hour');
    return '$_temp0';
  }

  @override
  String get chatTimelineNow => 'Now';

  @override
  String chatTimelineUpdated(String when) {
    return 'updated $when';
  }

  @override
  String chatTimelineShare(String percent) {
    return '$percent of its group';
  }

  @override
  String chatTimelineTaskCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count tasks', one: '1 task');
    return '$_temp0';
  }

  @override
  String get chatTimelineAsk => 'For you';

  @override
  String get chatTimelinePaused => 'Paused';

  @override
  String get chatTimelinePause => 'Pause';

  @override
  String get chatTimelineResume => 'Resume';

  @override
  String get chatTimelinePausePlan => 'Pause the whole plan';

  @override
  String get chatTimelineResumePlan => 'Resume the whole plan';

  @override
  String get chatTimelinePauseHint => 'DSH stops at a safe point and keeps the progress made';

  @override
  String get chatTimelineResumeHint => 'DSH picks up where it stopped';

  @override
  String get chatTimelineDiscuss => 'Note';

  @override
  String get chatTimelineDiscussHint => 'Saved on the timeline; DSH reads and replies at a safe point';

  @override
  String get chatTimelinePriority => 'Priority';

  @override
  String get chatTimelinePriorityNone => 'None';

  @override
  String get chatTimelineActions => 'More actions';

  @override
  String chatTimelineAbout(String title) {
    return 'About “$title”';
  }

  @override
  String get chatTimelineNoteHint => 'What should DSH know…';

  @override
  String get chatTimelineNoteSend => 'Send';

  @override
  String get chatTimelineYou => 'You';

  @override
  String get chatTimelineAsked => 'DSH will act on it at a safe point';

  @override
  String get chatTimelineNoted => 'Note sent to DSH';

  @override
  String get chatTimelineSavedOnly => 'Saved on the timeline, but DSH wasn’t told. You can tell it again later';

  @override
  String get chatTimelineUnavailable => 'This host can’t change the timeline from the phone';

  @override
  String get chatTimelineEditFailed => 'That didn’t go through. Try again';

  @override
  String get chatTimelineReceiptWaiting => 'Waiting for DSH';

  @override
  String get chatTimelineReceiptSending => 'Sending';

  @override
  String get chatTimelineReceiptUnknown => 'May not have arrived';

  @override
  String get chatTimelineOutcomeApplied => 'Done';

  @override
  String get chatTimelineOutcomeCompleted => 'Completed';

  @override
  String get chatTimelineOutcomeAnswered => 'Answered';

  @override
  String get chatTimelineOutcomeUnavailable => 'Couldn’t be done';

  @override
  String get chatTimelineOutcomeSuperseded => 'Replaced by a newer request';

  @override
  String get chatTimelineMsgControls => 'Work controls';

  @override
  String get chatTimelineMsgNotes => 'Discussion';

  @override
  String get chatTimelineMsgTask => 'Task';

  @override
  String get chatTimelineMsgPlan => 'Plan';

  @override
  String get chatTimelineMsgLatest => 'Latest update';

  @override
  String get chatTimelineMsgDetails => 'Details';

  @override
  String get chatTimelineMsgReference => 'Reply reference';

  @override
  String get chatTimelineMsgPause =>
      'At a safe checkpoint, pause active and pending tasks in this scope and record why. Keep saved progress and existing blockers. Continue other requested work if any, or finish the turn.';

  @override
  String get chatTimelineMsgResume =>
      'Continue the selected work, preserving progress. Check blocked dependencies and activate an eligible leaf before working.';

  @override
  String get chatTimelineMsgControlReply =>
      'Record any task state changes. Use the reply reference with timeline_reply to report the outcome or blocker.';

  @override
  String get chatTimelineMsgNoteRequest =>
      'At a safe checkpoint, address the user’s message. Save the outcome with timeline_reply using the reply reference, then continue ongoing work.';

  @override
  String get chatTimelineMsgUserNote => 'User message';

  @override
  String get chatTimelineChronicle => 'Chronicle';

  @override
  String get chatTimelineChronicleAll => 'All';

  @override
  String get chatTimelineChronicleReports => 'Reports';

  @override
  String get chatTimelineChronicleMilestones => 'Task updates';

  @override
  String get chatTimelineChronicleDiscussions => 'Discussions';

  @override
  String get chatTimelineChronicleEmpty => 'Nothing here yet';

  @override
  String chatTimelineCalls(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count calls', one: '1 call');
    return '$_temp0';
  }

  @override
  String chatTimelineMoved(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count tasks moved', one: '1 task moved');
    return '$_temp0';
  }

  @override
  String chatTimelineHiatus(String span) {
    return 'Idle $span';
  }

  @override
  String chatTimelineShowMore(int count) {
    return '$count more';
  }

  @override
  String get chatTimelineShowLess => 'Show less';

  @override
  String get chatTimelineReadMore => 'Read all';

  @override
  String get chatTimelineChildReports => 'Child reports';

  @override
  String chatTimelineInspectRollup(String levels) {
    return 'Child reports ($levels)';
  }

  @override
  String get chatTimelineAwaitingReply => 'Waiting for DSH';

  @override
  String get chatTimelineOpenDetails => 'Details';

  @override
  String get chatTimelineHistory => 'History';

  @override
  String get chatTimelineRelatedReports => 'Related reports';

  @override
  String get chatTimelineSubtasks => 'Subtasks';

  @override
  String get chatTimelineDescription => 'Description';

  @override
  String get chatTimelineDetailsText => 'Details';

  @override
  String get chatTimelineLatestNote => 'Latest note';

  @override
  String get chatTimelineUnits => 'Done';

  @override
  String get chatTimelineWeight => 'Weight';

  @override
  String get chatTimelineMode => 'Order';

  @override
  String get chatTimelineSerial => 'One by one';

  @override
  String get chatTimelineParallel => 'In parallel';

  @override
  String get chatTimelineCreated => 'Created';

  @override
  String get chatTimelineLastUpdate => 'Updated';

  @override
  String get chatTimelineActiveWindow => 'Active';

  @override
  String get chatTimelineCoverage => 'Covers';

  @override
  String get chatTimelineWorked => 'Worked';

  @override
  String chatTimelineWorkedFor(String span) {
    return 'worked $span';
  }

  @override
  String get chatTimelineToolCalls => 'Tool calls';

  @override
  String get chatTimelineCadence => 'Cadence';

  @override
  String get chatTimelineProgressLines => 'Progress';

  @override
  String get chatTimelineWindowTasks => 'Tasks moved in this period';

  @override
  String chatTimelineAllNotes(int count) {
    return 'All $count discussions';
  }

  @override
  String chatTimelineReportError(String error) {
    return 'The latest report failed: $error';
  }

  @override
  String get chatTimelineGone => 'This is no longer in the Timeline';

  @override
  String chatTimelineRenamed(String title) {
    return 'Then called “$title”';
  }

  @override
  String get chatTimelineMsgReport => 'Report';

  @override
  String get chatTimelineMsgProgress => 'Progress';

  @override
  String get chatTimelineMsgUncertain => 'Open questions';

  @override
  String get chatTimelineMsgUserActions => 'Things you can do';

  @override
  String chatTimelineSpanDays(int days, int hours) {
    return '${days}d ${hours}h';
  }

  @override
  String chatTimelineSpanDaysOnly(int days) {
    String _temp0 = intl.Intl.pluralLogic(days, locale: localeName, other: '$days days', one: '1 day');
    return '$_temp0';
  }

  @override
  String get chatRetrying => 'Retrying…';

  @override
  String get chatContinuing => 'Continuing…';

  @override
  String get chatHtmlPage => 'Web page';

  @override
  String chatHtmlFixMessage(String title, String errors) {
    return 'The page “$title” hit errors:\n$errors\nPlease fix them and give the complete HTML again.';
  }

  @override
  String get commonCancel => 'Cancel';

  @override
  String get commonRetry => 'Retry';

  @override
  String get commonClose => 'Close';

  @override
  String get commonCopied => 'Copied';

  @override
  String get commonSave => 'Save';

  @override
  String get commonSettings => 'Settings';

  @override
  String get commonBack => 'Back';

  @override
  String get commonCopy => 'Copy';

  @override
  String get commonDone => 'Done';

  @override
  String get commonDelete => 'Delete';

  @override
  String get commonInstall => 'Install';

  @override
  String get commonShare => 'Share';

  @override
  String get commonAdd => 'Add';

  @override
  String get commonEdit => 'Edit';

  @override
  String get commonClear => 'Clear';

  @override
  String get commonCollapse => 'Show less';

  @override
  String get commonEnable => 'Enable';

  @override
  String get commonOpen => 'Open';

  @override
  String get commonDetails => 'Details';

  @override
  String get commonMore => 'More';

  @override
  String get commonCreate => 'Create';

  @override
  String get commonSend => 'Send';

  @override
  String get commonStop => 'Stop';

  @override
  String get commonPaste => 'Paste';

  @override
  String get commonHide => 'Hide';

  @override
  String get commonLater => 'Later';

  @override
  String get commonConfirm => 'Confirm';

  @override
  String get commonRename => 'Rename';

  @override
  String get commonContinue => 'Continue';

  @override
  String get commonNotSet => 'Not set';

  @override
  String get commonDefault => 'Default';

  @override
  String get commonSaved => 'Saved';

  @override
  String get commonSaveFailed => 'Couldn’t save';

  @override
  String get commonSaveFailedRetry => 'Couldn’t save. Try again.';

  @override
  String get commonFailedTryAgain => 'Something went wrong. Try again.';

  @override
  String get commonEngineUnreachable => 'Can’t reach the engine';

  @override
  String get commonStorageFull => 'Not enough storage';

  @override
  String get commonConnectionFailed => 'Couldn’t connect';

  @override
  String get commonCopyLink => 'Copy link';

  @override
  String get commonOpenWith => 'Open in another app';

  @override
  String get commonOpenInWeb => 'Open in DSH Web';

  @override
  String get commonUntitledChat => 'Untitled chat';

  @override
  String get commonNewChat => 'New chat';

  @override
  String get commonYesterday => 'Yesterday';

  @override
  String get commonSignedIn => 'Signed in';

  @override
  String get commonSignIn => 'Sign in';

  @override
  String get commonSignOut => 'Sign out';

  @override
  String get commonThisPhone => 'This phone';

  @override
  String get commonRemoteHost => 'Remote host';

  @override
  String get commonWeb => 'Web';

  @override
  String get commonFollowSystem => 'System';

  @override
  String get commonLight => 'Light';

  @override
  String get commonDark => 'Dark';

  @override
  String get commonInProgress => 'In progress';

  @override
  String get commonCompleted => 'Completed';

  @override
  String get commonStopped => 'Stopped';

  @override
  String get commonCancelled => 'Cancelled';

  @override
  String get commonRunning => 'Running';

  @override
  String get commonPaused => 'Paused';

  @override
  String get commonDeclined => 'Declined';

  @override
  String get commonFailed => 'Failed';

  @override
  String get commonStopping => 'Stopping';

  @override
  String get commonWaitingApproval => 'Needs approval';

  @override
  String get commonWaitingAnswer => 'Needs your answer';

  @override
  String get commonNotConnected => 'Not connected';

  @override
  String get commonInstalled => 'Installed';

  @override
  String get commonName => 'Name';

  @override
  String get commonStatus => 'Status';

  @override
  String get commonVersion => 'Version';

  @override
  String get commonOther => 'Other';

  @override
  String get commonPin => 'Pin';

  @override
  String get commonReply => 'Reply';

  @override
  String get commonUpdate => 'Update';

  @override
  String get commonViewLogs => 'View logs';

  @override
  String commonItemCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count items', one: '1 item');
    return '$_temp0';
  }

  @override
  String commonMonthDay(String month, int day) {
    String _temp0 = intl.Intl.selectLogic(month, {
      '1': 'Jan',
      '2': 'Feb',
      '3': 'Mar',
      '4': 'Apr',
      '5': 'May',
      '6': 'Jun',
      '7': 'Jul',
      '8': 'Aug',
      '9': 'Sep',
      '10': 'Oct',
      '11': 'Nov',
      '12': 'Dec',
      'other': '$month',
    });
    return '$_temp0 $day';
  }

  @override
  String get companionPhoneConnectionReplaced =>
      'Another phone connection took over. Return to the current companion chat and retry.';

  @override
  String get companionPhoneSessionUnavailable =>
      'The host can’t find this companion session (or its preset changed). Reopen her room.';

  @override
  String get companionPhoneToolsConflict =>
      'Phone tools didn’t attach for this turn. Reopen the current companion chat and retry.';

  @override
  String get companionHostSelectionChanged => 'The host model changed. Check the current session before sending.';

  @override
  String get companionLocalDisconnected => 'Local engine disconnected. Make sure it’s running.';

  @override
  String get companionLocalUnavailable =>
      'The local engine can’t open the companion chat. Check the engine and companion preset.';

  @override
  String get companionLocalModelUnavailable =>
      'The local engine can’t use her previous model. Check your model settings.';

  @override
  String get companionContinuedOnPhone => 'The host missed that message, so this turn switched to Light mode.';

  @override
  String get companionLogOnDevice => 'On-device history';

  @override
  String companionSessionUsingTool(String tool) {
    return 'Using $tool';
  }

  @override
  String get companionTitle => 'Companion room';

  @override
  String get companionEntrySubtitle => 'Spend some time with her';

  @override
  String get companionDefaultName => 'her';

  @override
  String companionInputHint(String name) {
    return 'Say something to $name';
  }

  @override
  String get companionMenu => 'More';

  @override
  String get companionVoice => 'Voice';

  @override
  String get companionSystemAssistant => 'System digital assistant';

  @override
  String get companionAssistantChoose => 'Choose the default assistant';

  @override
  String get companionAssistantChooseHint =>
      'Set DSH Go Companion as your default assistant in Android Settings to summon her anytime.';

  @override
  String get companionAssistantSelected => 'She’s your default assistant. Tap to switch back anytime.';

  @override
  String get companionAssistantSettingsMissing =>
      'Can’t open the assistant picker. Search for “Default digital assistant” in Settings.';

  @override
  String get companionAssistantSharePage => 'Include page text on wake';

  @override
  String get companionAssistantSharePageHint =>
      'Shares only the screen text Android exposes with this turn; removable before sending.';

  @override
  String get companionAssistantPageAttached => 'Page text attached';

  @override
  String get companionAssistantCalendarAccess => 'Allow calendar access';

  @override
  String get companionAssistantCalendarHint =>
      'Lets her and phone tools read visible calendar events (results are sent to the active model).';

  @override
  String get companionAssistantCalendarAllowed => 'Calendar access is on. Tap to revoke in system permissions.';

  @override
  String get companionAssistantAppPermissions => 'Open Android app permissions';

  @override
  String get companionStop => 'Ask her to stop';

  @override
  String get companionSend => 'Send';

  @override
  String get companionNotConnected => 'I can\'t reach the engine right now. Tell me again in a bit?';

  @override
  String get companionSendFailed => 'That didn\'t get through. Say it again?';

  @override
  String get companionAgentRetryClosed =>
      'I may have already started on that, and I don\'t want to do it twice. Take a look in Tasks, then tell me whether to carry on?';

  @override
  String get companionPhoneRunStopped =>
      'The phone work stopped partway, so I paused rather than repeat a step. Check the phone as it is now, and tell me if I should carry on.';

  @override
  String get companionLogTitle => 'Log';

  @override
  String get companionContextUnsupported =>
      'This host is too old for her persona and memories—only your message gets sent. Update the host or switch to Light mode.';

  @override
  String get companionLogEmpty => 'Nothing said yet.';

  @override
  String get companionLogYou => 'You';

  @override
  String get companionLogOpenChat => 'Open in chat';

  @override
  String get companionLogOlder => 'Load earlier messages';

  @override
  String companionLogSteps(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count steps', one: '1 step');
    return '$_temp0';
  }

  @override
  String get companionLogFilterAll => 'All';

  @override
  String get companionLogFilterMedia => 'Images & files';

  @override
  String get companionLogFilterScreen => 'About your screen';

  @override
  String get companionLogSearch => 'Search messages';

  @override
  String get companionLogNoMatch => 'Nothing matches.';

  @override
  String get companionLogScreenTag => 'On screen';

  @override
  String get companionLogExpand => 'Expand the log';

  @override
  String get companionLogCollapse => 'Back to the room';

  @override
  String get companionLogHalf => 'Half-screen log';

  @override
  String get companionOrbFrameHint => 'Drag to move her, pinch to resize';

  @override
  String get companionOrbFrameReset => 'Reset';

  @override
  String get companionOrbFrameDone => 'Done';

  @override
  String get companionMenuHistory => 'View chat history';

  @override
  String get companionMenuRestart => 'Start over';

  @override
  String get companionMenuRestartHint => 'Begin a new conversation';

  @override
  String get companionMenuRestartConfirm => 'She’ll start fresh; earlier chats stay safely on the host.';

  @override
  String get companionMenuRemovePack => 'Remove assets';

  @override
  String get companionMenuRemoveConfirm =>
      'Deletes character assets on this phone only; chats stay intact. Re-import anytime.';

  @override
  String companionCreditAuthor(String name) {
    return 'By $name';
  }

  @override
  String get companionSetupTitle => 'Bring her home';

  @override
  String get companionSetupBody => 'Character assets are kept out of the app install. Import a zip pack to meet her.';

  @override
  String get companionSetupImport => 'Import asset pack';

  @override
  String get companionFailedTitle => 'She couldn\'t come out';

  @override
  String companionFailedBody(String reason) {
    return 'Couldn’t load her ($reason). Try re-importing the asset pack.';
  }

  @override
  String get companionFailedBodyPlain =>
      'Your companion didn\'t load just now. Try again first; if that doesn\'t help, import the asset pack again.';

  @override
  String get companionPackBroken => 'Can’t open this file—it may be damaged or not an asset pack.';

  @override
  String get companionPackRuntimeMismatch => 'This pack’s runtime doesn’t match your app version.';

  @override
  String get companionPackNoRuntime => 'Character-only pack—import a full asset pack with the runtime first.';

  @override
  String get companionPackNoModel => 'No Live2D model (.model3.json) found. Zip the entire model folder and retry.';

  @override
  String get companionPackUnsafe => 'Blocked: this pack contains disallowed files or paths.';

  @override
  String get companionPackTooLarge => 'This asset pack is too large.';

  @override
  String get companionPackStorage => 'Couldn\'t write the files. Check your phone\'s free storage.';

  @override
  String companionGreetFirst(String name) {
    return 'Hi, I\'m $name. I live here now, nice to meet you.';
  }

  @override
  String get companionGreetMorning => 'Morning! Don\'t skip breakfast today.';

  @override
  String get companionGreetNoon => 'It\'s noon already. Have you eaten?';

  @override
  String get companionGreetAfternoon => 'Good afternoon. I was just daydreaming.';

  @override
  String get companionGreetEvening => 'Good evening. How was your day?';

  @override
  String get companionGreetLate => 'Still up this late?';

  @override
  String get companionGreetLong => 'It\'s been a while! I thought you\'d forgotten me.';

  @override
  String get companionGreetBack => 'Hm? Back again.';

  @override
  String get companionGreetEasterEgg => 'I heard ten knocks over on the About page... did you find the hidden pass?';

  @override
  String get companionGreetStargazer =>
      'Whoa, I saw the star you lit for DSH Go! With your light ahead, the deep sea isn\'t dark at all.';

  @override
  String companionGreetWorkshopLikes(int total) {
    return 'Good news! Your Workshop creations have reached $total likes — people really love them.';
  }

  @override
  String companionGreetWorkshopLikesWork(String title, int total) {
    return 'Good news! Your “$title” has reached $total likes — people really love it.';
  }

  @override
  String companionGreetWorkshopDownloads(int total) {
    return 'Whoa, your Workshop creations have been installed $total times already!';
  }

  @override
  String companionGreetWorkshopDownloadsWork(String title, int total) {
    return 'Whoa, your “$title” has been installed $total times already!';
  }

  @override
  String get companionWake => 'Mm... I wasn\'t asleep. Just resting my eyes.';

  @override
  String get companionPat1 => 'Hehe... you can keep going a little longer.';

  @override
  String get companionPat2 => 'Mmm, that\'s nice.';

  @override
  String get companionPat3 => 'You\'re messing up my hair.';

  @override
  String get companionTapHead1 => 'What\'s up?';

  @override
  String get companionTapHead2 => 'Hm?';

  @override
  String get companionTapFace1 => 'Don\'t poke my face.';

  @override
  String get companionTapFace2 => 'Whoa, your hands are cold.';

  @override
  String get companionTapFace3 => 'Is there something on my face?';

  @override
  String get companionTapBody1 => 'Oh! You startled me.';

  @override
  String get companionTapBody2 => 'What is it?';

  @override
  String get companionTapBody3 => 'I just washed this apron!';

  @override
  String get companionTapTail1 => 'Tails are not for touching!';

  @override
  String get companionTapTail2 => 'Eek, that tickles.';

  @override
  String get companionTapTail3 => 'This is a very important tail.';

  @override
  String get companionTapLegs1 => 'Is something on the floor?';

  @override
  String get companionTapLegs2 => 'Where are you looking?';

  @override
  String get companionTease1 => 'Stop it, I\'m getting dizzy.';

  @override
  String get companionTease2 => 'One more poke and I\'m ignoring you!';

  @override
  String get companionTease3 => 'Don\'t you have anything better to do?';

  @override
  String get companionShake1 => 'Whoa, stop shaking!';

  @override
  String get companionShake2 => 'I\'m so dizzy… the water\'s sloshing everywhere.';

  @override
  String get companionShake3 => 'Keep that up and I\'ll start blowing bubbles!';

  @override
  String get companionShakeDizzy => 'My head is spinning…';

  @override
  String get companionStatusIdle => 'Daydreaming';

  @override
  String get companionStatusListening => 'Listening';

  @override
  String get companionStatusThinking => 'Thinking';

  @override
  String get companionStatusSpeaking => 'Talking';

  @override
  String get companionStatusSleeping => 'Asleep';

  @override
  String get companionStatusAway => 'Away';

  @override
  String get companionListening => 'Listening…';

  @override
  String get companionTouchHint => 'Try patting her head';

  @override
  String get companionArriving => 'She\'s swimming over…';

  @override
  String get companionPrivacyLine => 'Assets stay on this phone. Chats go through the current host.';

  @override
  String get companionMemoryTitle => 'What she remembers';

  @override
  String get companionMemoryCard => 'Card';

  @override
  String get companionMemoryPerson => 'Person';

  @override
  String get companionMemoryDiary => 'Diary';

  @override
  String get companionMemoryImpression => 'Her impression of you';

  @override
  String get companionMemorySearchTitle => 'Memory search';

  @override
  String get companionMemorySearchDescription =>
      'Download an ~24 MB model to search related memories right on this phone.';

  @override
  String get companionMemorySearchDownload => 'Download model';

  @override
  String get companionMemorySearchReady => 'Local model is ready';

  @override
  String get companionMemorySearchDownloading => 'Downloading…';

  @override
  String get companionMemorySearchFailed => 'Couldn’t prepare the local model. Retry the download.';

  @override
  String get companionMemorySearchUnavailable => 'Local memory search is not available on this device.';

  @override
  String companionMemoryScope(String host) {
    return 'Saved on $host, shared by both modes. You can edit or forget these anytime.';
  }

  @override
  String get companionMemoryAdd => 'Add';

  @override
  String get companionMemoryEdit => 'Update current details';

  @override
  String get companionMemorySave => 'Save';

  @override
  String get companionMemoryHint => 'For example: I like unsweetened tea and don\'t drink coffee';

  @override
  String get companionMemoryForget => 'Forget';

  @override
  String get companionMemoryForgetTitle => 'Have her forget this?';

  @override
  String get companionMemoryEmpty => 'Nothing saved yet';

  @override
  String get companionMemoryEmptyHint =>
      'She picks things up as you chat—or jot down anything you want her to remember.';

  @override
  String get companionMemoryUnsupported => 'This host can\'t keep her memories yet';

  @override
  String get companionMemoryUnsupportedHint =>
      'Unavailable over DSH Remote relay, or this host’s dsh-go bridge needs an update.';

  @override
  String get companionMemoryLoadFailed => 'Couldn\'t load';

  @override
  String get companionMemoryRetry => 'Retry';

  @override
  String get companionMemoryConflict => 'It was just changed elsewhere, so it\'s been refreshed';

  @override
  String get companionMemoryFull => 'The list is full. Delete some first';

  @override
  String get companionMemorySaveFailed => 'Couldn\'t save. Try again?';

  @override
  String get companionStatusSnacking => 'Having a snack';

  @override
  String get companionStatusPlaying => 'Playing with the bubble';

  @override
  String get companionStatusResting => 'Resting on the cushion';

  @override
  String get companionSnack1 => 'Nom! So good!';

  @override
  String get companionSnack2 => 'Seaweed flavour. Thank you.';

  @override
  String get companionSnack3 => 'Mm... can I have another?';

  @override
  String get companionPlay1 => 'Hey, got it!';

  @override
  String get companionPlay2 => 'The bubble is so squishy. Fun!';

  @override
  String get companionPlay3 => 'It floated back again.';

  @override
  String get companionRest1 => 'I\'ll lean here for a while, then.';

  @override
  String get companionRest2 => 'Go on, I\'m listening.';

  @override
  String get companionTouchHintHome => 'Tap the shell, the bubble and the cushion, or drag a snack to her mouth';

  @override
  String get companionMenuMode => 'How she talks';

  @override
  String get companionModeLight => 'Light';

  @override
  String get companionModeLightHint => 'Chat only. The phone talks to the model; no engine';

  @override
  String get companionModeFull => 'Full';

  @override
  String get companionModeFullHint => 'DSH on the host, with tools and phone control';

  @override
  String get companionModelTitle => 'Her model';

  @override
  String get companionModelFullHint => 'Screen remarks and memory use it too';

  @override
  String get companionModelFlash => 'DeepSeek Flash';

  @override
  String get companionModelFlashHint => 'Fast and cheap';

  @override
  String get companionModelPro => 'DeepSeek V4 Pro';

  @override
  String get companionModelProHint => 'Smarter, a bit slower and costlier';

  @override
  String get companionLightNoKey => 'Light mode needs a DeepSeek API key. Add one in Settings and we can talk.';

  @override
  String get companionLightBadKey => 'The API key seems wrong, or it is no longer valid.';

  @override
  String get companionLightBusy => 'It is busy over there. Tell me again in a bit?';

  @override
  String get companionNotConnectedTryLight =>
      'I can\'t reach your computer right now. Check the connection, or switch to Light in How she talks.';

  @override
  String get companionHostModelUnavailable =>
      'There isn\'t a model ready on your computer yet. Choose one so we can talk, or switch to Light in How she talks.';

  @override
  String get companionHostUnavailable =>
      'I can\'t start this chat through your computer yet. Check the connection and updates, or switch to Light in How she talks.';

  @override
  String get companionMenuRestartLightHint => 'Start a new conversation and keep earlier records';

  @override
  String get companionMenuRestartLightConfirm =>
      'Start a new conversation. Memories and earlier chat records will be kept.';

  @override
  String get companionInviteRest => 'Rest on the cushion with me for a bit?';

  @override
  String get companionInviteAccept => 'Sure';

  @override
  String get companionInviteDecline => 'Not now';

  @override
  String get companionInviteYes1 => 'Hehe, just for a little while.';

  @override
  String get companionInviteYes2 => 'I\'ll get comfy. You relax too.';

  @override
  String get companionMenuPace => 'How often she speaks up';

  @override
  String get companionPaceHint =>
      'She only speaks up when you sit quietly together—never late at night, and at most one invite per visit.';

  @override
  String get companionPaceQuiet => 'Quiet';

  @override
  String get companionPaceQuietHint => 'Never unasked; she talks when you talk to her';

  @override
  String get companionPaceRare => 'Now and then';

  @override
  String get companionPaceRareHint => 'Up to 2 times a day, at least 6 hours apart';

  @override
  String get companionPaceOften => 'Often';

  @override
  String get companionPaceOftenHint => 'Up to 6 times a day, at least 2 hours apart';

  @override
  String get companionPaceChatty => 'Chatty';

  @override
  String get companionPaceChattyHint => 'Up to 12 times a day, at least half an hour apart';

  @override
  String get companionSetupBundled => 'Bring her home';

  @override
  String get companionSetupBodyBundled =>
      'She’s bundled with the app—one tap unpacks her locally. You can also import other packs or zipped Live2D models.';

  @override
  String get companionSetupImportOther => 'Import another pack';

  @override
  String get companionMenuRemoveConfirmBundled =>
      'Deletes unpacked assets on this phone only; chats stay safe and you can bring her back anytime.';

  @override
  String get companionHug1 => 'Mm... a hug.';

  @override
  String get companionHug2 => 'I feel safe like this.';

  @override
  String get companionHug3 => 'A little longer, just a little.';

  @override
  String get companionBondTitle => 'You two';

  @override
  String get companionBond0 => 'Just met';

  @override
  String get companionBond1 => 'Familiar';

  @override
  String get companionBond2 => 'Friends';

  @override
  String get companionBond3 => 'Close';

  @override
  String get companionBond4 => 'Very close';

  @override
  String get companionBond5 => 'Inseparable';

  @override
  String get companionCloser1 => 'I think... I\'m not so nervous anymore.';

  @override
  String get companionCloser2 => 'Being with you feels easier and easier.';

  @override
  String get companionCloser3 => 'Keep coming back, okay? I\'ll miss you.';

  @override
  String get companionCloser4 => 'Even sitting quietly feels nice with you here.';

  @override
  String get companionCloser5 => 'Somewhere along the way, having you here became part of my day.';

  @override
  String get companionPatClose => 'I love it when you pat my head.';

  @override
  String get companionHugClose => 'You can hold me tighter, you know.';

  @override
  String get companionTaskDoneUntitled => 'Your task over there is done.';

  @override
  String get companionTaskFailedUntitled => 'Your task over there seems to have hit an error. Take a look?';

  @override
  String get companionTaskOpen => 'Take a look';

  @override
  String get companionMenuSignals => 'What she brings up';

  @override
  String get companionAlwaysOn => 'Stay with me';

  @override
  String get companionAlwaysOnHint => 'Keeps her in your notification shade so you can reply even outside her room.';

  @override
  String get companionAlwaysOnRunning => 'She\'s with you in the notifications';

  @override
  String get companionAlwaysOnNoNotify => 'Notifications are off; turn them on to reply to her there';

  @override
  String get companionAlwaysOnFailed => 'She couldn\'t stay this time; try turning it on again';

  @override
  String get companionSignalsHint =>
      'Local-only remarks in her room—never sent to the model. Shares quota with “How often she speaks up” (off at night or on Quiet).';

  @override
  String get companionSignalState => 'Keep track of other conversations';

  @override
  String get companionSignalStateHint => 'She notices when another conversation on this host finishes or fails';

  @override
  String get companionSignalSpeech => 'Mention it';

  @override
  String get companionSignalSpeechHint => 'She says a short line while you\'re quiet';

  @override
  String get companionSignalVoice => 'Say it out loud';

  @override
  String get companionSignalVoiceHint => 'Reads the line aloud when her voice is on';

  @override
  String get companionSignalNight => 'Late-night reminder to rest';

  @override
  String get companionSignalNightHint => 'After a while in her room late at night, she gently reminds you once';

  @override
  String get companionSignalLateUse => 'It\'s so late and you\'re still here with me... maybe rest a little?';

  @override
  String get companionRecallTitle => 'Remember things in full mode';

  @override
  String get companionRecallHint => 'Turning it on starts a new conversation; changing what she remembers turns it off';

  @override
  String get companionRecallConfirm =>
      'Sends up to 12 confirmed memories with every full-mode reply and starts a fresh chat (the current one stays in your list). Editing memories turns this off automatically.';

  @override
  String get companionRecallTurnOn => 'Turn on';

  @override
  String get companionRecallOn => 'From this new conversation on, I\'ll keep in mind what you asked me to remember.';

  @override
  String get companionRecallBusy => 'Another conversation is already using automatic recall. Turn it off there first.';

  @override
  String get companionRecallUnsupported => 'This host can\'t turn on automatic recall right now';

  @override
  String get companionRecallFailed => 'Automatic recall didn\'t turn on. Try again.';

  @override
  String get companionRecallOff => 'Automatic recall is off. Your next message starts a new conversation.';

  @override
  String get companionRecallOffFailed => 'Automatic recall didn\'t turn off. Try again.';

  @override
  String get companionRecallStopped =>
      'Auto-recall paused after a memory change and started a new chat. Re-enable anytime in the menu.';

  @override
  String get companionMenuVoice => 'Her voice';

  @override
  String get companionMenuVoiceHint => 'Reads her words aloud with the phone\'s own voice';

  @override
  String get companionVoiceHello => 'Hi, this is my voice. Keep it on if you like it.';

  @override
  String get companionVoiceUnavailable =>
      'No Chinese voice installed. Add one under Text-to-speech in system settings.';

  @override
  String get companionWidgetWaiting => 'Waiting for you in the room';

  @override
  String get companionVoiceOn => 'Let her speak';

  @override
  String get companionVoiceOffHint => 'When you turn it on, she says hello in the chosen voice first.';

  @override
  String get companionVoiceOff => 'Off';

  @override
  String get companionVoiceSource => 'Voice';

  @override
  String get companionVoiceSystem => 'The phone\'s own';

  @override
  String get companionVoiceSystemHint => 'System text-to-speech, works offline';

  @override
  String get companionVoiceOpenai => 'OpenAI-compatible API';

  @override
  String get companionVoiceOpenaiHint =>
      'Works with OpenAI, SiliconFlow, and self-hosted GPT-SoVITS, CosyVoice, or edge-tts';

  @override
  String get companionVoiceCustom => 'Custom HTTP';

  @override
  String get companionVoiceCustomHint => 'Anything else: describe the request and the reply';

  @override
  String get companionVoiceApi => 'API';

  @override
  String get companionVoiceBase => 'Address';

  @override
  String get companionVoiceBaseHelper => 'Up to /v1; the app adds /audio/speech';

  @override
  String get companionVoiceKeyHelper => 'Kept in this phone\'s secure storage';

  @override
  String get companionVoiceModel => 'Model';

  @override
  String get companionVoiceVoice => 'Voice';

  @override
  String get companionVoiceVoiceHelper => 'The service\'s voice name, like alloy, or a speaker on your own server';

  @override
  String get companionVoiceRequest => 'Request';

  @override
  String get companionVoiceUrl => 'Request URL';

  @override
  String get companionVoiceUrlHelper => '{text} works in the URL too';

  @override
  String get companionVoiceMethod => 'Method';

  @override
  String get companionVoiceHeaders => 'Headers';

  @override
  String get companionVoiceHeadersHelper => 'One per line; kept in secure storage';

  @override
  String get companionVoiceBody => 'Body';

  @override
  String get companionVoiceBodyHelper => '{text} becomes what she says';

  @override
  String get companionVoiceField => 'Audio field';

  @override
  String get companionVoiceFieldHelper =>
      'For JSON replies, enter the audio field path (e.g. data.audio, base64 or URL); leave blank for raw audio';

  @override
  String get companionVoicePrivacy => 'What she says is sent to the service you enter.';

  @override
  String get companionVoicePreview => 'Preview';

  @override
  String get companionVoicePreviewing => 'Requesting…';

  @override
  String get companionVoicePreviewOk => 'It works. Did you hear her?';

  @override
  String companionVoicePreviewFailed(String reason) {
    return 'Didn\'t work: $reason';
  }

  @override
  String get companionVoiceNotSetUp => 'Fill in the address above first.';

  @override
  String get companionVoiceFallback => 'Couldn\'t reach her voice service, so the phone\'s own voice stood in';

  @override
  String get companionGreetFirstNameless => 'Hi, I live here now. Nice to meet you.';

  @override
  String companionRenamed(String name) {
    return '\"$name\"... okay, that\'s my name from now on.';
  }

  @override
  String get companionVoicePreset => 'Popular services';

  @override
  String get companionVoicePresetHint => 'Xiaomi MiMo, OpenAI, SiliconFlow, Alibaba Model Studio: just add a key';

  @override
  String get companionVoiceService => 'Service';

  @override
  String companionVoiceKeyWhere(String site) {
    return 'Get one at $site; kept in this phone\'s secure storage';
  }

  @override
  String get companionVoiceVoiceCustomHelper => 'Pick one, or type a voice ID the service gave you';

  @override
  String get companionVoiceStyle => 'Speaking style';

  @override
  String get companionVoiceStyleHelper =>
      'Describe her tone and the service reads in it; leave empty for the default gentle girl\'s voice';

  @override
  String get companionVoiceFemale => 'female';

  @override
  String get companionVoiceMale => 'male';

  @override
  String get companionClonePreset => 'Preset voices';

  @override
  String get companionCloneMine => 'Clone a voice';

  @override
  String get companionVoicePresetVoice => 'Preset voice';

  @override
  String get companionCloneRecording => 'Recording';

  @override
  String get companionCloneHelper =>
      'Pick a 5–30s clean single-speaker mp3/wav (≤7 MB) of yourself or someone who consented. Sent to Xiaomi on every spoken line.';

  @override
  String get companionCloneNone => 'No recording yet';

  @override
  String companionCloneReady(String detail) {
    return 'Uploaded · $detail';
  }

  @override
  String companionCloneSeconds(int n) {
    return '$n s';
  }

  @override
  String get companionClonePick => 'Choose a recording';

  @override
  String get companionCloneReplace => 'Replace';

  @override
  String get companionCloneTooLarge => 'The recording is too large (7 MB at most). Trim it and try again.';

  @override
  String get companionCloneNotAudio => 'Only mp3 or wav recordings work.';

  @override
  String get companionCloneFailed => 'Couldn\'t read that recording.';

  @override
  String get companionMenuPersona => 'About her';

  @override
  String get companionPersonaName => 'Name';

  @override
  String get companionPersonaNameHelper => 'Leave empty for the pack\'s name';

  @override
  String get companionPersonaCallMe => 'What she calls you';

  @override
  String get companionPersonaCallMeHint => 'e.g. Sam';

  @override
  String get companionPersonaCallMeHelper => 'Leave empty for nothing in particular';

  @override
  String get companionPersonaText => 'Persona';

  @override
  String get companionPersonaTextLabel => 'Who she is and how she talks';

  @override
  String get companionPersonaTextHelper =>
      'Write her personality, backstory, voice, and boundaries freely; the app only adds expression tags.';

  @override
  String get companionPersonaReset => 'Reset';

  @override
  String get companionPersonaFooter => 'Active next reply in Light mode, or on your next message in Full mode.';

  @override
  String get companionMenuMoves => 'Moves and faces';

  @override
  String get companionMovesHint =>
      'Model expressions & motions: enabled ones are available to the AI (up to 24 each, in order). Tap a name to rename, ▶ to preview.';

  @override
  String get companionMovesNone =>
      'This model brings no expressions or motions of its own; she uses her built-in ones.';

  @override
  String get companionMovesRename => 'Rename';

  @override
  String get companionMovesTry => 'Try it';

  @override
  String get companionPackLegacyModel =>
      'Old Cubism 2 model (.moc)—this phone only reads Cubism 3+ (.moc3). Re-export as moc3 in Cubism Editor and retry.';

  @override
  String companionFailedMocVersion(String version, String latest) {
    return 'Model is too new (moc v$version; supported up to v$latest). Re-export for an older version in Cubism Editor.';
  }

  @override
  String get companionMenuAdapt => 'Fit this model';

  @override
  String get companionAdaptHint =>
      'Uses your model (billed per call) to map her head, eyes, expressions, and touch zones.\n\nSends only names, parameter lists, your note, and the current map—never model files or textures.';

  @override
  String get companionAdaptOffer =>
      'This model needs a quick one-time AI fitting (billed to your key; sends parameter names only, never model files). Future imports auto-fit unless turned off in the menu.';

  @override
  String get companionAdaptOfferYes => 'Fit it';

  @override
  String get companionAdaptOfferNo => 'Not now';

  @override
  String get companionAdaptNote => 'What\'s off? (optional)';

  @override
  String get companionAdaptNoteHint =>
      'For example: patting her head does nothing, her face goes dark when she\'s happy';

  @override
  String get companionAdaptRun => 'Let the AI fit it';

  @override
  String get companionAdaptUndo => 'Undo the fitting';

  @override
  String get companionAdaptAuto => 'Fit new models when they\'re imported';

  @override
  String get companionAdaptStart => 'Let me get used to this new body…';

  @override
  String get companionAdaptDone => 'There, I\'ve got the hang of this body.';

  @override
  String companionAdaptDoneNote(String note) {
    return 'There, I\'ve got the hang of this body. $note';
  }

  @override
  String get companionAdaptUndone => 'OK, back to how I was.';

  @override
  String get companionAdaptNoKey => 'To fit me with your model, add an API key in Settings first.';

  @override
  String companionAdaptFailed(String reason) {
    return 'That didn\'t work ($reason). You can try again from Fit this model in the menu.';
  }

  @override
  String get companionAdaptUnreadable => 'the model\'s answer made no sense';

  @override
  String get companionAdaptEmpty => 'the model found nothing to match';

  @override
  String get companionAdaptNetwork => 'no connection';

  @override
  String get companionMemoryMigrationPending =>
      'Some older memories have not moved yet. The originals are still kept. You can try again later.';

  @override
  String get companionMemoryWaiting => 'Memory extraction is waiting. Your original words are saved on this phone.';

  @override
  String get companionMemoryWidgetPending => 'The old line on the widget will clear shortly.';

  @override
  String get companionMemoryConfiguration =>
      'This channel is not ready to save new memories automatically. Your words are kept; you can still edit memories.';

  @override
  String get companionMemoryWording => 'Edit wording only';

  @override
  String get companionMemoryPin => 'Pin';

  @override
  String get companionMemoryUnpin => 'Unpin';

  @override
  String get companionMemoryConfirmReality => 'This is true of my real life';

  @override
  String get companionMemorySources => 'My original words';

  @override
  String get companionMemoryEditSource => 'Edit these words';

  @override
  String get companionMemoryDeleteSource => 'Delete the phone copy';

  @override
  String get companionMemoryDeleteSourceHint =>
      'Deletes this phone copy and memories relying solely on it; host chats and other copies stay safe.';

  @override
  String get companionMemoryNoSource => 'This was written by hand, or its original source is no longer available.';

  @override
  String get companionMemoryCleanupUnknown =>
      'I can\'t confirm all the original messages that should be deleted. Nothing was deleted.';

  @override
  String get companionMemoryTooLong => 'Too long to extract automatically from this version';

  @override
  String get companionMemoryNotExtracted => 'This batch was not saved as memories';

  @override
  String get companionMemoryPending => 'Not processed yet';

  @override
  String get companionMemorySourceKept => 'Original words kept';

  @override
  String get companionMemoryDisplayOnly => 'Old record, kept for viewing';

  @override
  String get companionMemoryCancelled => 'Plan cancelled';

  @override
  String get companionMemoryLess => 'Bring this up less';

  @override
  String get companionMemoryNever => 'Do not bring this up';

  @override
  String get companionMemoryNormal => 'Okay to bring up again';

  @override
  String get companionMemoryCancelPlan => 'Cancel this plan';

  @override
  String get companionMemoryActions => 'Options for this memory';

  @override
  String get companionMemoryWhich => 'Which one do you mean?';

  @override
  String get companionMemoryForgotten => 'Okay, it\'s forgotten.';

  @override
  String get companionMemoryNeverDone => 'Okay, I won\'t bring it up.';

  @override
  String get companionMemoryLessDone => 'Okay, I\'ll mention it less.';

  @override
  String get companionMemoryNormalDone => 'Sure, we can talk about it whenever you like.';

  @override
  String get companionMemoryCancelledDone => 'Okay, I won\'t wait to ask you about it.';

  @override
  String get companionMemoryCorrected => 'Oh, I had that mixed up.';

  @override
  String get companionMemoryHostSourceRemaining =>
      'Phone copy deleted. The host chat remains—delete it from your chat list if needed.';

  @override
  String get companionMemoryHostRestarted =>
      'The host has restarted. Your message is saved; tap Send again to continue.';

  @override
  String get companionMemoryUsage => 'Model usage';

  @override
  String get companionMemoryUsageHint =>
      'Recent captured companion calls. “Unknown” isn’t free; costs are estimates, not provider bills.';

  @override
  String get companionMemoryUsageUnknown => 'Unknown';

  @override
  String get companionMemoryUsageExtract => 'Memory extraction';

  @override
  String get companionMemoryUsageOrganize => 'Memory consolidation';

  @override
  String get companionMemoryUsageChat => 'Chat';

  @override
  String get companionMemoryUsageWaiting => 'Waiting for usage records';

  @override
  String get companionMemoryUsageIncomplete => 'Usage coverage is incomplete; known records are kept';

  @override
  String get companionMemoryUsageInput => 'Uncached input';

  @override
  String get companionMemoryUsageCacheRead => 'Cache read';

  @override
  String get companionMemoryUsageCacheWrite => 'Cache write';

  @override
  String get companionMemoryUsageOutput => 'Output';

  @override
  String get companionMemoryUsageCost => 'Estimated cost';

  @override
  String get companionMemoryUsageNotSent => 'Not sent locally';

  @override
  String get companionMemoryUsageEmpty => 'No usage recorded yet';

  @override
  String get companionMemoryHostUnsupported => 'This host is too old for her memories—update the host to enable them.';

  @override
  String get companionMemoryPostponedDone => 'Okay, let\'s pick it up once you have a new time.';

  @override
  String get companionTasksTitle => 'Errands';

  @override
  String get companionTasksEmpty => 'You haven\'t asked me to do anything yet.';

  @override
  String get companionTasksEarlier => 'Earlier errands';

  @override
  String get companionTaskMissing => 'I can\'t find this one anymore.';

  @override
  String get companionTaskChanged => 'This was changed later. I\'m going with the latest.';

  @override
  String get companionReminderEdit => 'Change reminder';

  @override
  String get companionReminderCancel => 'Don\'t remind me';

  @override
  String get companionReminderText => 'Remind you about';

  @override
  String get companionReminderWhen => 'Date and time';

  @override
  String get companionReminderWhenHint => 'Like 2026-11-21 08:00';

  @override
  String get companionReminderZone => 'Time zone';

  @override
  String get companionReminderZoneHint => 'Like Asia/Shanghai or +08:00';

  @override
  String get companionReminderQueued => 'Okay, I\'ve saved the reminder request. I haven\'t confirmed it\'s set.';

  @override
  String get companionReminderDone => 'All set. I\'ll ping you on time.';

  @override
  String get companionReminderUnknown => 'I\'m not sure this one got set. Mind checking your system alarms?';

  @override
  String get companionReminderFailed => 'Sorry, I couldn\'t set this one.';

  @override
  String get companionReminderCancelled => 'Okay, I won\'t remind you about this.';

  @override
  String get companionReminderTextMissing => 'What should I remind you about?';

  @override
  String get companionReminderDateMissing => 'Which day should I remind you?';

  @override
  String get companionReminderTimeMissing => 'What time that day?';

  @override
  String get companionReminderZoneMissing => 'Which time zone should I use?';

  @override
  String get companionReminderGap => 'That time gets skipped that day (daylight saving). Pick another time?';

  @override
  String get companionReminderOverlap => 'That time happens twice that day. Which one?';

  @override
  String get companionReminderFirst => 'The first one';

  @override
  String get companionReminderSecond => 'The second one';

  @override
  String get companionReminderNotificationsMissing =>
      'Set! Turn on notifications in system settings so I can actually reach you.';

  @override
  String get companionReminderChannelMissing =>
      'Set! Enable the Reminders notification channel in system settings so it can ring.';

  @override
  String get companionReminderGroupMissing =>
      'Set! Enable the reminder notification group in system settings so it can ring.';

  @override
  String get companionReminderTimePassed => 'That time has already passed, so I didn\'t ring late.';

  @override
  String get companionReminderInvalidTime =>
      'I didn\'t quite get that time. Tell me the date, time and time zone again?';

  @override
  String get companionReminderCancelUnknown =>
      'Your request to cancel is saved. I haven\'t confirmed that this reminder has been removed.';

  @override
  String get companionReminderWhich => 'Which one do you mean? Tap it in Errands.';

  @override
  String get companionReminderSyntax => 'Tell me when, like “Remind me tomorrow at 08:00 to bring my ID”.';

  @override
  String get companionReminderSaveFailed => 'That didn\'t save. What you wrote is still here. Try again?';

  @override
  String get companionReminderSettings => 'Open system settings';

  @override
  String get companionReminderCheck => 'Refresh';

  @override
  String get companionReminderUnknownNotification => 'This reminder may have gone off already. I\'m not sure.';

  @override
  String companionReminderUnhandled(String text) {
    return 'I can\'t help with this part yet: $text';
  }

  @override
  String companionReminderCancelSource(String text) {
    return 'Cancel the reminder to $text';
  }

  @override
  String get companionReminderNotHere => 'This one wasn\'t set on this phone, so I can\'t change or cancel it here.';

  @override
  String get companionReminderPlatformUnavailable =>
      'I can\'t see your phone\'s reminders right now. Check back in a bit?';

  @override
  String get companionReminderPastRegistration => 'It was set up before.';

  @override
  String get companionLookupAccepted => 'Okay, I\'ll look it up and leave what I find in Errands.';

  @override
  String get companionLookupSyntax => 'Which museum or library, and which day? Tell me its full name and the date.';

  @override
  String get companionLookupDateMissing => 'Which day should I check? Give me a specific date.';

  @override
  String get companionLookupZoneMissing => 'What time zone is it in? Tell me the date and time zone together.';

  @override
  String get companionLookupWhich => 'Which lookup should I drop? Tap it in Errands.';

  @override
  String get companionLookupQueued => 'I\'m looking it up. One moment.';

  @override
  String get companionLookupDone => 'Found it. Where I read it is below.';

  @override
  String get companionLookupPartial => 'I found some of it, but I still can\'t say for sure about that day.';

  @override
  String get companionLookupFailed => 'I couldn\'t find anything solid this time, so I can\'t say.';

  @override
  String get companionLookupUnknown => 'I didn\'t get a clear answer this time. I won\'t look it up again for now.';

  @override
  String get companionLookupCancelled => 'Okay, I won\'t look it up.';

  @override
  String get companionLookupCancelUnknown =>
      'Your request to stop is saved. I haven\'t confirmed that the original lookup has stopped.';

  @override
  String get companionLookupUnavailable => 'I can\'t reach anywhere to look this up right now, so no answer yet.';

  @override
  String get companionLookupDeadline => 'The time we agreed on has passed, so I stopped here.';

  @override
  String get companionLookupInputLimit => 'There\'s too much to read at once, so here\'s where I looked.';

  @override
  String get companionLookupQueryLong => 'That name is a bit long. Is there a shorter name I won\'t mix up?';

  @override
  String get companionLookupAnswerIncomplete =>
      'I found the pages but haven\'t pieced it together yet. Here\'s where I looked.';

  @override
  String get companionLookupNotHere => 'This wasn\'t looked up on this phone, so I can only show you what I found.';

  @override
  String get companionLookupSources => 'Where I looked';

  @override
  String get companionLookupSearchOnly => 'Only saw the search snippet; didn\'t open the page';

  @override
  String get companionLookupNoTitle => 'No title';

  @override
  String get companionLookupCancel => 'Don\'t look it up';

  @override
  String get companionLookupSaveFailed => 'That didn\'t go through. Try again in a bit?';

  @override
  String companionLookupCancelSource(String name) {
    return 'Cancel the lookup for $name';
  }

  @override
  String companionLookupObservedAt(String time) {
    return 'Read at $time';
  }

  @override
  String companionLookupViewSources(String name) {
    return 'See where I looked · $name';
  }

  @override
  String get companionNotesTitle => 'Turn notes into a to-do list';

  @override
  String get companionNotesView => 'Take a look';

  @override
  String get companionNotesSyntax =>
      'Which day’s notes should I tidy, and keep going if you leave? Pick the folder next.';

  @override
  String get companionNotesDateMissing => 'The date, time zone or deadline isn\'t clear yet. Tell me again?';

  @override
  String get companionNotesConnect => 'Connect the computer with your notes first, then pick the folder.';

  @override
  String get companionNotesOriginalHost =>
      'This lives on the computer you used before. Connect to it and I\'ll pick it back up.';

  @override
  String get companionNotesUnavailable => 'This computer can\'t take this on right now.';

  @override
  String get companionNotesNoDirectory => 'No folder picked yet, so I haven\'t started.';

  @override
  String get companionNotesChooseDirectory => 'Pick the notes folder';

  @override
  String get companionNotesChooseOutput => 'Pick where to save it';

  @override
  String get companionNotesKeepDirectory => 'Same notes folder';

  @override
  String get companionNotesKeepOutput => 'Same save folder';

  @override
  String get companionNotesWhich => 'Which one should I drop? Tap it in Errands.';

  @override
  String get companionNotesQueued => 'Got it. Waiting for the computer to pick it up.';

  @override
  String get companionNotesRunning => 'The computer has accepted this task. The result isn\'t ready yet.';

  @override
  String get companionNotesDone => 'Done. The to-do list is saved as a new file. Tap to read it.';

  @override
  String get companionNotesPartial => 'It stopped partway. You can look at what’s there so far.';

  @override
  String get companionNotesFailed => 'This one didn\'t work out.';

  @override
  String get companionNotesWaiting => 'This can\'t continue yet. The request is still here.';

  @override
  String get companionNotesUnknown => 'I\'m not sure what\'s happening on the computer right now.';

  @override
  String get companionNotesCancelUnknown =>
      'Your request to stop is saved, but I haven\'t confirmed that the computer has stopped. Files it already wrote will stay.';

  @override
  String get companionNotesCancelled => 'Okay, I\'ve stopped. Files already written are still there.';

  @override
  String get companionNotesPauseUnavailable =>
      'I paused because I can’t tell if you’ve left yet. Want me to keep going in the background instead?';

  @override
  String get companionNotesOpportunityLost =>
      'Missed the computer while it was offline, and you asked not to wait. Say the word if you still want it.';

  @override
  String get companionNotesDeadline => 'The deadline we agreed on has passed, so I won\'t keep going.';

  @override
  String get companionNotesOriginalPending => 'The computer got your change. Give it a moment to catch up.';

  @override
  String get companionNotesSaveFailed => 'That didn\'t go through. It\'s still here. Try again in a bit?';

  @override
  String get companionNotesModifiedDay =>
      'I’ll turn that day’s edited Markdown/text notes into a to-do page without touching the originals.';

  @override
  String get companionNotesNoInputs => 'No notes in this folder changed that day, so there\'s no to-do list.';

  @override
  String get companionNotesOutputExists => 'A file with that name already exists, so I left it alone. Pick a new name.';

  @override
  String get companionNotesFileCountLimit =>
      'More than 20 notes match. That’s a lot. Try a smaller folder, or split it up?';

  @override
  String get companionNotesFileSizeLimit =>
      'One note is over 64 KiB, too long for me. Narrow it down; I\'d rather not read just half.';

  @override
  String get companionNotesTotalSizeLimit => 'These notes add up to more than 256 KiB. Narrow it down, or split it up?';

  @override
  String get companionNotesModelLimit =>
      'That\'s more than I can read at once. Narrow it down; I\'d rather not read just half.';

  @override
  String get companionNotesPause => 'Stop when I leave';

  @override
  String get companionNotesForegroundStart => 'Continue here';

  @override
  String get companionNotesForegroundReady =>
      'The computer works while you’re here and pauses when you leave; we’ll check in when you’re back.';

  @override
  String get companionNotesForegroundUnknown => 'I haven\'t confirmed the computer\'s progress yet. Refresh to check.';

  @override
  String get companionNotesContinue => 'Keep going after I leave';

  @override
  String get companionNotesAllowQueue => 'If the computer is offline, wait for it';

  @override
  String get companionNotesNoQueue => 'If the computer is offline, don\'t wait';

  @override
  String get companionNotesApproval => 'The computer needs your okay to keep going.';

  @override
  String get companionNotesOpenFile => 'Read the to-do list';

  @override
  String get companionNotesFileMissing => 'I can\'t find this file anymore, and I didn\'t remake it.';

  @override
  String get companionNotesFileChanged => 'This file was changed later; it\'s not what I wrote anymore.';

  @override
  String get companionNotesFileUnknown => 'I can\'t open this file right now.';

  @override
  String get companionNotesCancel => 'Don\'t do it';

  @override
  String get companionNotesEdit => 'Change it';

  @override
  String get companionNotesDate => 'Which day’s notes';

  @override
  String get companionNotesFilename => 'New file name (.md or .txt)';

  @override
  String get companionNotesDeadlineField => 'New deadline (leave blank to keep it)';

  @override
  String get companionNotesClearDeadline => 'No deadline';

  @override
  String get companionNotesKeepDeadline => 'Same deadline';

  @override
  String companionNotesSourceDirectory(String path) {
    return 'Notes in: $path';
  }

  @override
  String companionNotesOutputDirectory(String path) {
    return 'Saved to: $path';
  }

  @override
  String companionNotesDue(String time) {
    return 'Done by $time';
  }

  @override
  String companionNotesCancelSource(String name) {
    return 'Cancel the notes task for “$name”';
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
    return 'Change the notes task: notes from $date, save as “$name”, deadline: $deadline; $afterExit; $queue; $source; $output.';
  }

  @override
  String get companionNotesRetry => 'Let the computer keep going';

  @override
  String get companionNotesSubmitSaved => 'Hand it to the computer now';

  @override
  String get companionNotesResendOriginal => 'Hand it to the computer again';

  @override
  String get companionNotesResendCancel => 'Tell the computer to stop again';

  @override
  String get companionNotesResendAmend => 'Send the change to the computer again';

  @override
  String get companionMapChoose => 'Which map app would you like to use?';

  @override
  String get companionMapSystemChoice => 'Let me choose in the system';

  @override
  String get companionMapDone => 'The address was handed to the map app.';

  @override
  String get companionMapUnknown => 'Not sure if the map opened—won’t launch it again automatically.';

  @override
  String get companionMapCancelled => 'Cancelled (if the map already opened, it stays open).';

  @override
  String get companionMapUnavailable => 'Maps are unavailable right now. You can still copy the address.';

  @override
  String get companionMapNotHere => 'Earlier record—copy the address or open it again anytime.';

  @override
  String get companionMapFailed => 'The map did not open. The address is here to copy.';

  @override
  String get companionMapChoiceWaiting => 'The app chooser opened; not sure which map got the address yet.';

  @override
  String get companionMapWaiting => 'The map has not opened this time. The address is saved.';

  @override
  String get companionMapQueued => 'The address is saved. The map has not opened yet.';

  @override
  String get companionMapSyntax => 'Give one full address, e.g. 在地图打开「文华路 18 号东门」 (pick one if there are several).';

  @override
  String get companionMapWhich => 'Which address? Pick it in Errands.';

  @override
  String get companionMapNoTarget => 'No map was selected, so nothing has opened.';

  @override
  String get companionMapSaveFailed => 'I could not confirm whether the map opened. I will not retry automatically.';

  @override
  String companionMapTarget(String label) {
    return 'Selected map: $label';
  }

  @override
  String get companionMapCopy => 'Copy original address';

  @override
  String get companionMapView => 'View address';

  @override
  String get companionMapReopen => 'Open again';

  @override
  String get companionMapCancel => 'Cancel this opening';

  @override
  String get companionMapReopenSource => 'Open this address in a map again';

  @override
  String get companionMapCancelSource => 'Cancel opening this address in a map';

  @override
  String get companionFindTitle => 'Find drafts';

  @override
  String get companionFindSyntax =>
      'Tell me which folder (top level only), the edit date, whether to run after you leave, and any deadline.';

  @override
  String get companionFindWhich => 'Which search would you like to stop? You can select it in your tasks.';

  @override
  String get companionFindConnect =>
      'No folder has been selected on this computer yet. Connect to it and choose one first.';

  @override
  String get companionFindSavedDirectory => 'Choose a folder you used before';

  @override
  String get companionFindSeven => 'Did you mean seven in the morning or evening?';

  @override
  String get companionFindMorningSeven => '07:00 in the morning';

  @override
  String get companionFindEveningSeven => '19:00 in the evening';

  @override
  String get companionFindDeadlineMissing => 'The deadline is not settled yet, so this search has not started.';

  @override
  String companionFindChooseDirectory(String name) {
    return 'Choose the “$name” folder';
  }

  @override
  String get companionFindChooseAgain => 'Choose another folder';

  @override
  String get companionFindKeepDirectory => 'Keep the same folder';

  @override
  String get companionFindUnavailable => 'This computer cannot find and open your drafts yet.';

  @override
  String get companionFindNoDirectory => 'No folder has been selected, so this search has not started.';

  @override
  String get companionFindDone => 'The search is finished. The results are below.';

  @override
  String get companionFindPartial =>
      'I could not finish the whole search. Found drafts and unfinished areas are listed below.';

  @override
  String get companionFindFailed => 'This search could not finish. The earlier record is still here.';

  @override
  String get companionFindWaiting => 'The search cannot continue yet. You can check again later.';

  @override
  String get companionFindCancelled => 'The search has stopped. The earlier results are still here.';

  @override
  String get companionFindCancelUnknown =>
      'Your request to stop is saved, but I have not confirmed that the computer stopped. Earlier results remain.';

  @override
  String get companionFindCancel => 'Stop searching';

  @override
  String get companionFindCancelSource => 'Cancel this draft search';

  @override
  String companionFindAmendSource(
    String date,
    String formats,
    String deadline,
    String afterExit,
    String queue,
    String source,
  ) {
    return 'Change this search: only $formats files modified on $date at this level. Deadline: $deadline; $afterExit; $queue; $source.';
  }

  @override
  String get companionFindDate => 'Draft modification date';

  @override
  String companionFindScope(String formats) {
    return 'Only $formats files modified on this day at this level. Originals stay unchanged.';
  }

  @override
  String companionFindSourceDirectory(String path) {
    return 'Search folder: $path';
  }

  @override
  String get companionFindReport => 'Drafts found this time';

  @override
  String get companionFindPreviousReport => 'Earlier search results';

  @override
  String companionFindCoverage(String entries, String supported, String matches) {
    return 'Checked $entries entries, including $supported in the selected formats, and found $matches drafts matching the date.';
  }

  @override
  String get companionFindEnumerationComplete =>
      'Finished scanning file names at this level (files added mid-search may not appear).';

  @override
  String get companionFindEnumerationPartial => 'Some areas have not been searched completely.';

  @override
  String get companionFindEntryLimit =>
      'This search checks up to 200 entries. The remaining entries have not been checked.';

  @override
  String get companionFindCandidateLimit => 'More than 20 drafts match the date. The first 20 are listed here.';

  @override
  String get companionFindEmpty => 'No draft in the selected formats and date was found in the area searched.';

  @override
  String companionFindGap(String name) {
    return 'This item still needs checking: $name';
  }

  @override
  String companionFindModified(String time) {
    return 'Modified: $time';
  }

  @override
  String get companionFindWasOpenable =>
      'This draft opened at the time. Opening it now will check whether it has changed.';

  @override
  String get companionFindWasUnreadable => 'This draft could not be read at the time.';

  @override
  String get companionFindOpenSource => 'Open this original';

  @override
  String get companionFindSourceOffline => 'The list is still here. Connect to the original computer to open a draft.';

  @override
  String get companionFindSourceMissing => 'This draft can no longer be found. The earlier search list is still here.';

  @override
  String get companionFindSourceChanged =>
      'This draft has been replaced or modified. I cannot confirm it is still the same draft.';

  @override
  String get companionFindSourceUnreadable =>
      'This draft could not be opened in full. It has not been replaced with a different file.';

  @override
  String get companionFindSourceUnknown =>
      'This draft cannot be opened right now. Connect to the original computer and try again.';

  @override
  String get companionFindDeadline => 'Deadline passed—no new search will start, and existing results stay.';

  @override
  String get companionFindOriginalPending =>
      'The computer received the changes and still needs to confirm the original search.';

  @override
  String get companionFindUnknown =>
      'I have not confirmed whether the computer received this search or how far it got.';

  @override
  String get companionCompareTitle => 'Compare two drafts';

  @override
  String get companionCompareA => 'A · earlier draft';

  @override
  String get companionCompareB => 'B · later draft';

  @override
  String get companionCompareSyntax =>
      'Pick A (older) and B (newer), plus whether to wait for the computer, continue after leaving, and any deadline.';

  @override
  String get companionCompareWhich => 'Which comparison should stop? Open that task and choose Stop.';

  @override
  String get companionCompareDeadlineMissing =>
      'The deadline is not clear yet. Please specify the date, time, and time zone.';

  @override
  String get companionCompareUnavailable => 'This computer cannot compare two drafts yet.';

  @override
  String get companionCompareConnect =>
      'Connect the original computer to pick A and B first (no cached picks offline yet).';

  @override
  String get companionCompareAmbiguousFile =>
      'More than one selected draft has this name. Connect to the original computer to choose it again.';

  @override
  String get companionCompareNoInputs =>
      'Both original drafts have not been selected, so this comparison has not started.';

  @override
  String get companionCompareOriginalHost =>
      'The agreement and any existing result are kept. Connect the original computer to check again.';

  @override
  String get companionCompareSaveFailed =>
      'The comparison could not be confirmed yet. Please check this task again later.';

  @override
  String companionCompareSaved(String side) {
    return 'Choose a previously selected $side';
  }

  @override
  String companionCompareChooseDirectory(String side) {
    return 'Choose the folder containing $side';
  }

  @override
  String companionCompareFilename(String side) {
    return 'Enter the file name for $side';
  }

  @override
  String get companionCompareFileLimit =>
      'Enter the exact filename in that folder (Markdown/txt, ≤64 KiB each). Originals are never edited.';

  @override
  String get companionCompareFilenameMissing => 'Enter a file name.';

  @override
  String get companionCompareQueued => 'Both drafts are saved, waiting for the computer.';

  @override
  String get companionCompareRunning => 'The computer has accepted this task. The comparison isn\'t ready yet.';

  @override
  String get companionCompareDone => 'The comparison of the two drafts is ready.';

  @override
  String get companionComparePartial =>
      'This comparison is only partly complete. Verified changes and remaining gaps are shown below.';

  @override
  String get companionCompareCancelled => 'Further comparison has stopped. Any previous comparison is kept.';

  @override
  String get companionCompareCancelUnknown =>
      'The stop request is saved, but the computer has not confirmed it yet. Existing results are kept.';

  @override
  String get companionCompareWaiting =>
      'This comparison cannot continue yet. The original selections and agreement are kept.';

  @override
  String get companionCompareUnknown =>
      'The computer’s progress is not clear yet. The comparison will not automatically restart.';

  @override
  String get companionCompareFailed =>
      'The comparison could not be completed. This task did not edit the original files.';

  @override
  String get companionCompareDeadline =>
      'The original deadline has passed. This comparison will not be moved to a later time.';

  @override
  String get companionCompareOriginalPending =>
      'The change is saved, but the original comparison agreement still needs to be delivered.';

  @override
  String get companionCompareReport => 'This comparison';

  @override
  String get companionCompareUnfinishedReport => 'An unfinished comparison';

  @override
  String get companionComparePreviousReport => 'Previous comparison';

  @override
  String get companionCompareUnread => 'This draft has not been read completely.';

  @override
  String get companionCompareChanged =>
      'This draft was read, but its original version could not be confirmed when the result was prepared.';

  @override
  String get companionCompareIncomplete => 'Some parts are still unfinished. The verified text changes are kept.';

  @override
  String get companionCompareIdentical => 'The two drafts read for this comparison contain no text changes.';

  @override
  String companionCompareCoverage(String total, String shown) {
    return 'This comparison found $total groups of text changes and shows $shown of them.';
  }

  @override
  String get companionCompareSourceOrder => 'Verified changes in document order (rehearsal priorities not ranked yet).';

  @override
  String companionCompareDifference(String number) {
    return 'Text change $number';
  }

  @override
  String get companionCompareNoExcerpt => 'There is no short source excerpt to show on this side.';

  @override
  String get companionCompareSuggestions => 'Rehearsal suggestions';

  @override
  String companionComparePractice(String number, String practice) {
    return 'Change $number: $practice';
  }

  @override
  String get companionCompareSuggestionsUnknown =>
      'Rehearsal suggestions are still unconfirmed. Verified text changes are kept.';

  @override
  String get companionCompareSuggestionsMissing =>
      'Rehearsal suggestions are not ready. Verified text changes are kept.';

  @override
  String companionCompareParagraph(String range) {
    return 'Paragraph $range';
  }

  @override
  String companionCompareBetween(String before, String after) {
    return 'Between paragraphs $before and $after';
  }

  @override
  String companionCompareAfter(String number) {
    return 'After paragraph $number';
  }

  @override
  String companionCompareBefore(String number) {
    return 'Before paragraph $number';
  }

  @override
  String companionCompareLines(String range) {
    return 'Near line $range';
  }

  @override
  String get companionCompareCancel => 'Stop comparing';

  @override
  String get companionCompareCancelSource => 'Cancel this comparison and keep any result already returned.';

  @override
  String companionCompareAmendSource(String deadline, String exit, String queue, String inputs) {
    return 'Change this comparison: $deadline; $exit; $queue; $inputs. Leave both original files unchanged.';
  }

  @override
  String get companionCompareChooseAgain => 'Choose A and B again';

  @override
  String get companionCompareKeepInputs => 'Keep the originally selected A and B';

  @override
  String get companionCompareNewDeadline => 'Uses your current local time zone; leave blank to keep the old deadline.';

  @override
  String get companionReceiptTitle => 'Receipt table';

  @override
  String get companionReceiptSyntax =>
      'Tell me the four receipts, new workbook name, and whether to continue after you leave. I never overwrite existing files.';

  @override
  String get companionReceiptUnavailable => 'This computer cannot prepare this receipt table yet.';

  @override
  String get companionReceiptConnect =>
      'Reconnect the original computer to pick all four receipts and the output folder—I won’t guess them.';

  @override
  String get companionReceiptWhich => 'Which table should stop? Open that task and cancel it there.';

  @override
  String get companionReceiptSaveFailed =>
      'This request has not been handed over successfully. Your words are kept for another try.';

  @override
  String get companionReceiptOriginalHost => 'Reconnect the original computer to continue or check the result.';

  @override
  String get companionReceiptNoInputs =>
      'The four receipts and output folder have not all been chosen. Nothing will be handed over yet.';

  @override
  String companionReceiptInput(String index) {
    return 'Receipt $index';
  }

  @override
  String companionReceiptSavedInput(String index) {
    return 'Choose a previously selected receipt for position $index';
  }

  @override
  String companionReceiptChooseDirectory(String index) {
    return 'Which folder contains receipt $index?';
  }

  @override
  String companionReceiptFilename(String index) {
    return 'Filename of receipt $index';
  }

  @override
  String companionReceiptFormats(String formats) {
    return 'Reads $formats up to 4 MiB each. Enter a filename inside the chosen folder.';
  }

  @override
  String get companionReceiptSavedOutput => 'Which previously selected folder should hold the new workbook?';

  @override
  String get companionReceiptQueued => 'Saved on the phone; not yet handed to the computer.';

  @override
  String get companionReceiptRunning => 'The computer accepted the request; no workbook is ready yet.';

  @override
  String get companionReceiptDone => 'The new workbook is ready and the requested fields are verified.';

  @override
  String get companionReceiptPartial => 'The new workbook is ready, with the unverified fields noted in it.';

  @override
  String get companionReceiptCancelled => 'No further work will be done. Any workbook already written remains.';

  @override
  String get companionReceiptFailed =>
      'No new workbook could be delivered. The observations already made are kept below.';

  @override
  String get companionReceiptWaiting => 'This task is waiting for what it needs; the workbook is not ready.';

  @override
  String get companionReceiptUnknown =>
      'It is not yet clear whether the workbook was written. Check the original task before making another.';

  @override
  String get companionReceiptCancelUnknown =>
      'Stop request saved; still checking with the computer whether a workbook was already written.';

  @override
  String get companionReceiptNoFields =>
      'No verified fields found across the four receipts, so no empty workbook was created.';

  @override
  String get companionReceiptOutputExists => 'That filename already exists—didn’t overwrite it. Give me a new name.';

  @override
  String get companionReceiptDeadline => 'Deadline passed—no new work will start, and earlier results stay visible.';

  @override
  String get companionReceiptOriginalPending =>
      'The computer has not received the complete original request and will not start the workbook yet.';

  @override
  String get companionReceiptReport => 'Receipt fields observed';

  @override
  String get companionReceiptPreviousReport => 'Earlier receipt observations';

  @override
  String companionReceiptCoverage(String count) {
    return 'In this result, $count of the four receipts have verified fields.';
  }

  @override
  String get companionReceiptImageScope =>
      'Read the PDF text layer only; dates or fields inside images remain unverified.';

  @override
  String get companionReceiptUnread => 'This original has not been read completely.';

  @override
  String get companionReceiptParseFailed => 'Text could not be fully extracted from this original.';

  @override
  String get companionReceiptChanged => 'Couldn’t verify it’s still the original file, so this row stays unverified.';

  @override
  String get companionReceiptDate => 'Date';

  @override
  String get companionReceiptItem => 'Item';

  @override
  String get companionReceiptAmount => 'Amount';

  @override
  String companionReceiptUnverified(String reason) {
    return 'Unverified: $reason';
  }

  @override
  String get companionReceiptFieldUnknown => 'the original text does not establish this field';

  @override
  String companionReceiptSourcePosition(String from, String to) {
    return 'Lines $from–$to';
  }

  @override
  String companionReceiptPdfPosition(String page, String from, String to) {
    return 'Page $page, extracted text lines $from–$to';
  }

  @override
  String companionReceiptOpenWorkbook(String name) {
    return 'Open $name';
  }

  @override
  String get companionReceiptOpenFailed =>
      'Can’t open that workbook right now. Its record is kept and it won’t be recreated automatically.';

  @override
  String get companionReceiptChooseAgain => 'Choose the four receipts again';

  @override
  String get companionReceiptKeepInputs => 'Keep the same four receipts';

  @override
  String get companionReceiptOutputName => 'New workbook filename (.xlsx)';

  @override
  String get companionReceiptCancelSource =>
      'Cancel this receipt task; stop unfinished work and keep any workbook already written.';

  @override
  String companionReceiptAmendSource(
    String name,
    String deadline,
    String afterExit,
    String queue,
    String inputs,
    String output,
  ) {
    return 'Amend this receipt task to create $name; deadline: $deadline; after leaving: $afterExit; wait for computer: $queue; originals: $inputs; output folder: $output.';
  }

  @override
  String get companionReceiptNoText => 'No usable text layer was read. Fields in images remain unverified.';

  @override
  String get companionReceiptPassword => 'The original requires a password and could not be read.';

  @override
  String get companionReceiptPdfUnavailable => 'This computer cannot extract PDF text yet.';

  @override
  String get companionReceiptLimit => 'The file exceeds this task’s size, page, or text limit.';

  @override
  String get companionReceiptDateUnknown => 'A complete date could not be verified, or the date is ambiguous.';

  @override
  String get companionReceiptItemUnknown => 'A clear item description could not be verified.';

  @override
  String get companionReceiptAmountUnknown => 'The amount or currency could not be confirmed.';

  @override
  String get companionReceiptKeepOutput => 'Keep the original output folder';

  @override
  String get companionReceiptPriorResult =>
      'The workbook from the earlier agreement was found; the new agreement has not been completed.';

  @override
  String get companionLegacyConversation => 'Earlier conversation (character not recorded)';

  @override
  String get companionScreen => 'Watch the screen with me';

  @override
  String get companionScreenHint =>
      'She watches along and chimes in when something catches her eye. Screenshots and screen text aren’t saved.';

  @override
  String get companionScreenSwitch => 'Let her watch with you';

  @override
  String get companionScreenNeedsAccess =>
      'Turn on phone control\'s accessibility service first, or let her record the screen';

  @override
  String get companionScreenAllowProjection => 'Allow screen recording';

  @override
  String get companionScreenOpenAccessibility => 'Turn on accessibility (recommended)';

  @override
  String get companionScreenOpenAccessibilityHint => 'Reads the screen better and can see pictures';

  @override
  String companionScreenMuted(String time) {
    return 'Quiet until $time';
  }

  @override
  String get companionScreenUnmute => 'Resume now';

  @override
  String get companionScreenStatusOff => 'Off';

  @override
  String companionScreenStatusWatching(String frequency) {
    return 'Watching · $frequency';
  }

  @override
  String get companionScreenStatusBlind => 'Can’t see the screen — tap to allow';

  @override
  String get companionScreenStatusAway => 'Turn on “Stay with me” first';

  @override
  String get companionScreenVision => 'Look at pictures too';

  @override
  String get companionScreenVisionHint =>
      'Sends the picture, not just the text, to a model that can see images, with your last few messages so she can follow along. Checked for private content on the phone first; never saved.';

  @override
  String get companionScreenVisionTextOnly =>
      'Text-only with this capture mode; images need accessibility capture plus on-device OCR.';

  @override
  String get companionScreenVisionModel => 'Model for screen images';

  @override
  String get companionScreenMemory => 'Remember what you watch together';

  @override
  String get companionScreenMemoryHint =>
      'What you saw together, what she said and how you answered become shared memories and her diary';

  @override
  String get companionScreenMemoryNotSaved => 'This choice was not saved and may go back after a restart';

  @override
  String get companionScreenVisionChoose => 'Choose a model that accepts images';

  @override
  String get companionScreenVisionAvailable =>
      'This model supports images—sent only when on-device OCR is on, never saved.';

  @override
  String get companionScreenVisionChecking => 'Checking the selected model; text only for now';

  @override
  String get companionScreenVisionUnavailable =>
      'This connection or model can\'t take images, so screen watching uses text';

  @override
  String get companionScreenFrequency => 'How often she speaks';

  @override
  String get companionScreenQuiet => 'Quiet';

  @override
  String get companionScreenQuietHint => 'Rarely, only when it matters';

  @override
  String get companionScreenNormal => 'Normal';

  @override
  String get companionScreenNormalHint => 'A word when something catches her eye';

  @override
  String get companionScreenChatty => 'Chatty';

  @override
  String get companionScreenChattyHint => 'Talks with you more often';

  @override
  String get companionScreenLive => 'Live';

  @override
  String get companionScreenLiveHint => 'Keeps watching and can speak several times a minute; costs the most';

  @override
  String get companionScreenPerHour => 'Most lines an hour';

  @override
  String get companionScreenPerHourNone => 'No limit';

  @override
  String companionScreenPerHourCount(int count) {
    return '$count';
  }

  @override
  String get companionScreenUsageAccess => 'Let her know which app you\'re using';

  @override
  String get companionScreenUsageAccessHint => 'Screen recording needs this to tell which app you’re in';

  @override
  String companionScreenCost(String amount) {
    return 'About ¥$amount today';
  }

  @override
  String companionScreenCostAtLeast(String amount) {
    return 'At least ¥$amount today';
  }

  @override
  String get companionNotices => 'She keeps an eye on your notifications';

  @override
  String get companionNoticesHint =>
      'When an app you pick gets a notification, she takes a look and only speaks up if it matters';

  @override
  String get companionNoticesNeedsAccess => 'One more step: let DSH Go read notifications';

  @override
  String get companionNoticesAllow => 'Allow';

  @override
  String get companionNoticesApps => 'Apps she looks at';

  @override
  String get companionNoticesAppsEmpty => 'Once this is on, apps that send you notifications show up here';

  @override
  String companionNoticesAppCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count in the last 7 days',
      one: '1 in the last 7 days',
    );
    return '$_temp0';
  }

  @override
  String get companionNoticesQuiet => 'No notifications lately';

  @override
  String companionNoticesToday(int received, int said) {
    String _temp0 = intl.Intl.pluralLogic(said, locale: localeName, other: '$said times', one: 'once');
    return '$received came in today · she spoke up $_temp0';
  }

  @override
  String get companionNoticesFooter =>
      'Sends notifications from selected apps only to her model (DeepSeek for now). Raw text isn’t saved—only her brief notes (deletable in Memories), plus local counts, usage, and dedup markers. Paused while locked.';

  @override
  String get companionNoticesFailed => 'That didn\'t go through; try again';

  @override
  String get companionNoticeLevelOff => 'Off';

  @override
  String get companionNoticeLevelOffHint => 'She doesn\'t read this app\'s notifications';

  @override
  String get companionNoticeLevelGlance => 'Glance';

  @override
  String get companionNoticeLevelGlanceHint => 'Only to decide whether to tell you; forgotten right after';

  @override
  String get companionNoticeLevelRemember => 'Remember';

  @override
  String get companionNoticeLevelRememberHint => 'News worth keeping, she notes down';

  @override
  String get companionMemoryAll => 'All';

  @override
  String get companionMemoryFromNotices => 'From notifications';

  @override
  String get companionMemoryNoticesClear => 'Clear all';

  @override
  String get companionMemoryNoticesClearTitle => 'Forget what she saw in notifications?';

  @override
  String get companionMemoryNoticesClearBody =>
      'Every note she made from notifications is deleted, and the same things won\'t be noted again.';

  @override
  String get companionPanelCompany => 'Company';

  @override
  String get companionPanelHer => 'Her';

  @override
  String get companionPanelTalk => 'Conversation';

  @override
  String get companionPanelMore => 'More';

  @override
  String get companionDrawerHere => 'Always here';

  @override
  String get companionDrawerRoom => 'Companion room';

  @override
  String get companionTabRoom => 'Room';

  @override
  String get companionTabMemory => 'Memories';

  @override
  String get companionTabTasks => 'Errands';

  @override
  String get companionTabHer => 'Her';

  @override
  String companionDrawerReminderToday(String time) {
    return 'Reminder at $time';
  }

  @override
  String companionDrawerReminderTomorrow(String time) {
    return 'Tomorrow $time';
  }

  @override
  String companionDrawerReminderLater(String date) {
    return 'Reminder $date';
  }

  @override
  String companionRawEraseAsk(String quote) {
    return 'Erase the original words too — “$quote”? It can\'t be undone.';
  }

  @override
  String companionRawEraseAskMany(String quote, int count) {
    return 'Erase the original words too — “$quote” and $count lines in all? It can\'t be undone.';
  }

  @override
  String get companionRawEraseYes => 'Erase';

  @override
  String get companionRawEraseNo => 'Keep';

  @override
  String get companionRawErased => 'Done, the original words are gone too.';

  @override
  String get companionRawKept => 'Okay, the original words stay.';

  @override
  String get companionRawEraseGone => 'Too late this time; the original words are still here.';

  @override
  String get companionSetupWorkshop => 'Find one in the Workshop';

  @override
  String get companionRosterTitle => 'Companions';

  @override
  String get companionRosterHere => 'In the room';

  @override
  String get companionRosterAdd => 'Add a companion';

  @override
  String get companionRosterBring => 'Bring her into the room';

  @override
  String get companionRosterRemove => 'Remove from this phone';

  @override
  String companionRosterRemoveConfirm(String name) {
    return 'Remove “$name” from this phone? Her files are deleted; memories and reminders stay.';
  }

  @override
  String get companionMemoryPaused => 'She can’t save new memories on her own right now';

  @override
  String get companionMemoryPausedKey => 'Light mode needs a model key on this phone first';

  @override
  String get companionMemoryPausedModel => 'Her conversation has no model yet';

  @override
  String get companionMemoryPausedTools => 'This model can’t use memory tools—try another';

  @override
  String get companionMemoryPausedHost =>
      'Can’t reach the host; once it’s back, she’ll catch up the next time you talk';

  @override
  String get companionFloatSetup => 'Open her room to finish setting her up.';

  @override
  String get companionFloatNotReady => 'She isn’t ready yet—open her room.';

  @override
  String get companionFloatCheckTurn => 'That didn’t go through—open her room to see this turn.';

  @override
  String get companionFloatFailed => 'This turn didn’t finish. Open her room to see where it stopped.';

  @override
  String get companionScreenVisionFailed =>
      'Pictures failed a few times: a failed glance falls back to text, and pictures are tried again next time';

  @override
  String get companionAppearanceTitle => 'Room appearance';

  @override
  String get companionAppearanceSubtitle => 'Accent color, brightness, and backdrop';

  @override
  String get companionAppearanceTheme => 'Accent color';

  @override
  String get companionAppearanceFollowApp => 'Match app';

  @override
  String get companionAppearanceBrightness => 'Brightness';

  @override
  String get companionAppearanceBackdrop => 'Room backdrop';

  @override
  String get companionBackdropTheme => 'Ambient glow';

  @override
  String get companionBackdropWater => 'Ocean scene';

  @override
  String get companionBackdropScene => 'Curated scenes';

  @override
  String get companionBackdropImage => 'Custom image';

  @override
  String get companionSceneAurora => 'Aurora night';

  @override
  String get companionSceneSunset => 'Warm dusk';

  @override
  String get companionSceneForest => 'Misty pines';

  @override
  String get companionSceneSakura => 'Sakura moon';

  @override
  String get companionBackdropPickImage => 'Choose image';

  @override
  String get companionBackdropChangeImage => 'Change image';

  @override
  String get companionBackdropClearImage => 'Remove image';

  @override
  String get companionBackdropBlur => 'Backdrop blur';

  @override
  String get companionBackdropDim => 'Backdrop scrim';

  @override
  String get companionBackdropImageFailed => 'Couldn’t load that image. Try another file.';

  @override
  String get companionAppearanceReset => 'Reset defaults';

  @override
  String get companionSpeechPullHint => 'Pull down for history';

  @override
  String get companionBindSessionTitle => 'Bind existing chat';

  @override
  String get companionBindSessionHint => 'Switch back to an earlier companion chat on this host';

  @override
  String get companionBindSessionSheetHint => 'Shows earlier companion chats on this host, including archived ones.';

  @override
  String get companionBindSessionDisconnected => 'Not connected to a host right now. Connect first to pick a chat.';

  @override
  String get companionBindSessionLoading => 'Looking for companion chats…';

  @override
  String get companionBindSessionEmpty => 'No other companion chats are available to bind on this host.';

  @override
  String get companionBindSessionLoadFailed => 'Couldn’t load the host’s chats right now. Try again later.';

  @override
  String get companionBindSessionCurrent => 'Current';

  @override
  String get companionBindSessionArchived => 'Archived';

  @override
  String get companionBindSessionConfirmTitle => 'Bind this chat?';

  @override
  String companionBindSessionConfirmBody(String title) {
    return 'Her room will switch to “$title” and archive the current room chat on the host. If you asked her to forget something earlier, anything already written in the older chat stays there.';
  }

  @override
  String get companionBindSessionConfirmAction => 'Bind';

  @override
  String get companionBindSessionDone => 'Switched back to that chat.';

  @override
  String get companionBindSessionUnsupported =>
      'This host engine is too old to rebind an existing chat. Update the host first.';

  @override
  String get companionBindSessionInUse => 'That chat is already bound to another companion.';

  @override
  String get companionBindSessionFailed => 'Couldn’t bind that chat. Try again later.';

  @override
  String get automaticDiagnosticsRecover => 'Recover local records';

  @override
  String get automaticDiagnosticsRecoverHint =>
      'Restores local analysis records only—skips past failures and won’t resend old requests.';

  @override
  String get automaticDiagnosticsTitle => 'Automatic failure analysis';

  @override
  String get automaticDiagnosticsHint =>
      'Off by default. Sends only locally in the foreground when ready; identical failures merge for 24h. Turning off stops new requests; sent data can’t be retracted.';

  @override
  String get automaticDiagnosticsConsentTitle => 'Enable automatic failure analysis?';

  @override
  String get automaticDiagnosticsConsent =>
      'When something breaks, the app sends redacted version, device, runtime, error, voice-stage, and exit details to your local model provider (model charges may apply). Never includes chats, recordings, credentials, or raw logs.\n\nReports open in a separate read-only chat without interrupting you, auto-fixing, or posting to GitHub. Turning off or switching hosts stops new runs; sent data can’t be retracted.';

  @override
  String get automaticDiagnosticsEnable => 'Agree and enable';

  @override
  String get automaticDiagnosticsOff => 'Off';

  @override
  String get automaticDiagnosticsWaiting => 'Waiting for local engine in foreground';

  @override
  String get automaticDiagnosticsReady => 'Enabled; waiting for a new failure';

  @override
  String get automaticDiagnosticsCollecting => 'Gathering failure details';

  @override
  String get automaticDiagnosticsAnalyzing => 'Analyzing in a separate chat (up to 2 min)';

  @override
  String get automaticDiagnosticsComplete => 'Analysis complete';

  @override
  String get automaticDiagnosticsCancelled => 'Analysis stopped; won’t auto-retry';

  @override
  String get automaticDiagnosticsFailed => 'Analysis failed; won’t auto-retry';

  @override
  String get automaticDiagnosticsStoreFailed => 'Couldn’t save diagnostics state; auto-analysis paused';

  @override
  String get automaticDiagnosticsCancelFailed => 'Couldn’t stop it—open the report chat to stop manually';

  @override
  String get automaticDiagnosticsViewReport => 'View latest analysis conversation';

  @override
  String get automaticDiagnosticsReportHint => 'Tap to view without interrupting your chat (may still be running).';

  @override
  String get automaticDiagnosticsReportTitle => 'Automatic failure analysis report';

  @override
  String get systemImeTitle => 'System input-method diagnostics';

  @override
  String get systemImeOhosTitle => 'This app\'s keyboard geometry';

  @override
  String get systemImeOhosCollect => 'Export recent keyboard geometry';

  @override
  String get systemImeOhosPrivacy =>
      'Reproduce the issue first. Captures only the last 120s of keyboard visibility, height, and insets (up to 64 entries)—no typed text or system IME logs.';

  @override
  String get systemImeOhosUnavailable => 'Main window unavailable—switch back to a chat and retry';

  @override
  String get systemImeCollect => 'Capture recent events';

  @override
  String get systemImePrivacy =>
      'Reproduce first; each capture requires native confirmation. Reads only fixed events from the last 120s (up to 64)—no typed text, raw logs, or auto-requested permissions.';

  @override
  String get systemImeEvidenceLimits =>
      'Note: show/hide requests don’t guarantee keyboard visibility, and empty or failed captures don’t prove things are fine.';

  @override
  String get systemImeNotCollected => 'Not collected';

  @override
  String get systemImeCollecting => 'Waiting for confirmation or capture…';

  @override
  String get systemImeRetained => 'Evidence retained';

  @override
  String get systemImeNoEvents => 'No matching events found';

  @override
  String get systemImeUnavailable => 'No active privileged channel selected';

  @override
  String get systemImeUnsupported => 'This version or channel does not support capture';

  @override
  String get systemImeDenied => 'This attempt was not approved';

  @override
  String get systemImeCancelled => 'This attempt was cancelled';

  @override
  String get systemImeBusy => 'Channel busy; try again later';

  @override
  String get systemImeTimeout => 'Capture timed out; try again';

  @override
  String get systemImeLimitExceeded => 'Capture limit exceeded; no events retained';

  @override
  String get systemImeFailed => 'Capture failed or response was invalid';

  @override
  String get systemImeEventCount => 'Retained events';

  @override
  String get systemImeCapturedAt => 'Captured at';

  @override
  String get systemImePermissions => 'Phone-control permissions (optional)';

  @override
  String get systemImePermissionsHint =>
      'Optional—no need to enable a privileged channel just for diagnostics, and prior permissions don’t auto-approve this capture.';

  @override
  String get systemImeClear => 'Clear evidence and cancel capture';

  @override
  String get systemImeMemory =>
      'Stored in memory only (cleared on restart; new captures overwrite old ones). Included only when you manually ask AI to diagnose or export a ZIP; clearing doesn’t remove exported files.';

  @override
  String get engineNewChatDefaultsLast => 'New chat defaults (last choice)';

  @override
  String get engineNewChatDefaultsFixed => 'New chat defaults (fixed)';

  @override
  String get engineNewChatUseLast => 'Last choice';

  @override
  String get engineNewChatUseFixed => 'Fixed default';

  @override
  String get engineNewChatDefaultsHint =>
      'Saved on this host; applies only to new chats’ model and thinking effort.\n\nPermissions keep their own default and never inherit temporary grants.';

  @override
  String get engineNewChatDefaultsLegacy =>
      'This engine only remembers your last choice—fixed defaults aren’t supported, and saves on switch can’t be confirmed.';

  @override
  String get engineNewChatDefaultsUnsupported => 'This host has no editable default model settings';

  @override
  String get engineNewChatDefaultsSelectionUnavailable =>
      'This model or thinking effort is no longer available. Choose again.';

  @override
  String get engineNewChatDefaultsInheritedEffort =>
      'Host base config sets a thinking effort that can’t be cleared here for non-thinking models. Update the host config first.';

  @override
  String get engineNewChatDefaultsSaving => 'Saving and confirming defaults…';

  @override
  String get engineNewChatDefaultsUnconfirmed =>
      'Couldn’t verify all defaults—host config or another client may have changed them. Refresh to check model and thinking effort.';

  @override
  String get engineModelDefaultSaveFailed =>
      'Switched model for this chat, but failed to save new-chat defaults. Retry in Settings › Models.';

  @override
  String get engineAccountSignedIn => 'Signed in to DeepSeek';

  @override
  String get engineAccountSignOutTitle => 'Sign out of DeepSeek?';

  @override
  String get engineAccountSignOutBusy =>
      'Signing out will immediately interrupt active tasks using account models. Your chats and files stay.';

  @override
  String get engineAccountSignOutBody =>
      'Account models will stop working. Your chats, files, and API key stay, and you can sign in again anytime.';

  @override
  String get engineAccountSignOutUnknown =>
      'Can’t check for active account-model tasks; if any are running, signing out will interrupt them.';

  @override
  String get engineAccountSignOutFailed => 'Couldn’t sign out. Try again later.';

  @override
  String get engineAccountTitle => 'Account';

  @override
  String get engineAccountRefresh => 'Refresh';

  @override
  String get engineAccountDeepSeek => 'DeepSeek account';

  @override
  String get engineAccountProfileUnavailable => 'Can’t load account details right now';

  @override
  String get engineAccountBalance => 'Balance';

  @override
  String get engineAccountBalanceHint => 'Account models are charged to your balance';

  @override
  String get engineAccountBalanceEngineOff => 'Start the engine to see your balance';

  @override
  String get engineAccountTopUp => 'Top up';

  @override
  String get engineAccountUsageDetails => 'Usage details';

  @override
  String get engineAccountToppedUpBalance => 'Topped-up balance';

  @override
  String get engineAccountGrantedBalance => 'Granted balance';

  @override
  String get engineAccountBalanceUnavailable => 'Can’t load your balance right now';

  @override
  String get engineAccountNoKeyNeeded => 'No API key needed when signed in';

  @override
  String get engineAccountUnsupported => 'This engine doesn’t support account sign-in';

  @override
  String get engineAccountSignInDeepSeek => 'Sign in with DeepSeek';

  @override
  String get engineAccountAutoStart => 'Signing in starts the engine automatically';

  @override
  String get engineAccountReplaceKey => 'Replace key';

  @override
  String get engineAccountClearKeyTitle => 'Clear API key?';

  @override
  String get engineAccountClearKeyBody =>
      'Removes the key saved in the app—and from the local engine too if it’s running.';

  @override
  String get engineAccountBrowserFailed => 'Couldn’t open the browser';

  @override
  String get engineAccountSignInSuccess => 'Signed in';

  @override
  String get engineAccountAlmostReady => 'Almost ready';

  @override
  String get engineAccountStartingEngine => 'Starting engine';

  @override
  String get engineAccountOpenSignInNext => 'The sign-in page opens next';

  @override
  String get engineAccountPreparingSignIn => 'Preparing sign-in';

  @override
  String get engineAccountOpenDeepSeekNext => 'Opening DeepSeek sign-in';

  @override
  String get engineAccountFinishInBrowser => 'Finish sign-in in your browser';

  @override
  String get engineAccountReturnToDsh => 'Return to DSH Go after signing in';

  @override
  String get engineAccountFinishingSignIn => 'Finishing sign-in';

  @override
  String get engineAccountSavingSignIn => 'Saving sign-in details';

  @override
  String get engineAccountAwaitingResult => 'Still waiting for sign-in';

  @override
  String get engineAccountCopySignInLink => 'Copy sign-in link';

  @override
  String get engineAccountReopenSignIn => 'Reopen sign-in';

  @override
  String get engineAccountCancelSignIn => 'Cancel sign-in';

  @override
  String get engineAccountSignInLinkCopied => 'Sign-in link copied';

  @override
  String get engineAccountSigningIn => 'Signing in';

  @override
  String get engineAccountSignedOut => 'Signed out';

  @override
  String get engineAccountUsageFact => 'Usage is charged to your account balance';

  @override
  String get engineAccountBrowserFact => 'Sign in with your browser. DSH never sees your password';

  @override
  String get engineAccountCredentialsFact => 'Sign-in credentials stay on this phone';

  @override
  String get engineSubagentTitle => 'Subagent';

  @override
  String get engineAgentLoopTitle => 'Agent loop';

  @override
  String get engineShellTitle => 'Command execution';

  @override
  String get engineSearchTitle => 'Web search';

  @override
  String get engineSearchNewApiBadge => 'New API';

  @override
  String get engineGeneralTitle => 'General';

  @override
  String get engineSettingsTitle => 'Engine parameters';

  @override
  String get engineSettingsReadFailed => 'Couldn’t load settings';

  @override
  String get engineSettingsRun => 'Runtime';

  @override
  String get engineSettingsPlugins => 'Plugins';

  @override
  String get engineSettingsPluginInventory => 'Plugin inventory';

  @override
  String get engineSettingsPluginStopped => 'Plugin isn’t running';

  @override
  String get engineSettingsEnablePlugin => 'Enable it to change its settings';

  @override
  String get engineSettingsNoEditableFields => 'No settings to change here';

  @override
  String get engineFieldRestoreDefault => 'Reset to default';

  @override
  String get engineFieldDecrease => 'Decrease';

  @override
  String get engineFieldIncrease => 'Increase';

  @override
  String get engineFieldRemove => 'Remove';

  @override
  String get engineFieldShow => 'Show';

  @override
  String get engineFieldFromEnvironment => 'Provided by the startup environment';

  @override
  String get engineFieldItem => 'item';

  @override
  String get engineFieldAlreadyAdded => 'Already added';

  @override
  String get engineFieldEnterName => 'Enter a name';

  @override
  String get engineFieldEnterNumber => 'Enter a number';

  @override
  String get engineFieldValue => 'Value';

  @override
  String get engineFieldNew => 'New';

  @override
  String get engineFieldRequired => 'Required';

  @override
  String get engineGeneralMissing => 'This host has no general settings';

  @override
  String get engineSettingsVersionRequired => 'Requires DSH 0.2.1 or later';

  @override
  String get engineGeneralWebDisplay => 'Web display';

  @override
  String get engineGeneralWebSending => 'Web sending';

  @override
  String get engineGeneralWebOnlyHint => 'Affects this host’s web app only, not native chat';

  @override
  String get engineGeneralData => 'Data';

  @override
  String get engineSubagentModelsTitle => 'Subagent models';

  @override
  String get engineChatLogTitle => 'Chat logs';

  @override
  String get engineThinkingTranslationTitle => 'Thinking translation';

  @override
  String get enginePluginIndexesTitle => 'Plugin market indexes';

  @override
  String get enginePermissionTitle => 'Permission';

  @override
  String get engineAgentPresetsTitle => 'Agent presets';

  @override
  String get engineDefaultModelTitle => 'Default model';

  @override
  String get engineWebAppearanceTitle => 'Web appearance';

  @override
  String get engineLanguageTitle => 'Language';

  @override
  String get engineFieldCommandTimeout => 'Command timeout';

  @override
  String get engineFieldMaxOutput => 'Output limit';

  @override
  String get engineFieldMaxTimeout => 'Max requested timeout';

  @override
  String get engineFieldMaxSpill => 'Spill file limit';

  @override
  String get engineFieldGracePeriod => 'Termination grace period';

  @override
  String get engineFieldDefaultCwd => 'Default working directory';

  @override
  String get engineFieldFollowChat => 'Follow chat';

  @override
  String get engineSubagentMaxDepth => 'Maximum recursion depth';

  @override
  String get engineFieldLayersUnit => 'levels';

  @override
  String get engineSubagentMaxActive => 'Max active subagents';

  @override
  String get engineFieldCountUnit => 'items';

  @override
  String get engineSubagentAllowModelChoice => 'Let AI choose subagent models';

  @override
  String get engineSubagentAllowedModels => 'Available models';

  @override
  String get engineAgentMaxParallelCalls => 'Parallel tool calls per step';

  @override
  String get engineFieldSearchProvider => 'Search service';

  @override
  String get engineFieldFetchProvider => 'Web fetch service';

  @override
  String get engineFieldBaseUrl => 'Service URL';

  @override
  String get engineSearchMaxUses => 'Max searches per request';

  @override
  String get engineFieldTimesUnit => 'times';

  @override
  String get engineSearchHelperModel => 'Helper model';

  @override
  String get engineFieldApiVersion => 'API version';

  @override
  String get engineFieldMaxTokens => 'Max output length';

  @override
  String get engineSearchResultsPerSearch => 'Results per search';

  @override
  String get engineFieldResultsUnit => 'results';

  @override
  String get engineSearchSendOriginalQuestion => 'Include your original question in searches';

  @override
  String get engineChatLogUpload => 'Upload chat logs to DeepSeek';

  @override
  String get engineTranslationProvider => 'Translation service';

  @override
  String get engineTranslationAccountPaid => 'DeepSeek account (paid)';

  @override
  String get engineTranslationApiPaid => 'DeepSeek API (paid)';

  @override
  String get engineTranslationTargetLanguage => 'Target language';

  @override
  String get engineTranslationFollowLanguage => 'Follow interface language';

  @override
  String get engineTranslationLanguageHint => 'Enter auto or a language code, such as zh, en or ja';

  @override
  String get enginePluginIndexSources => 'Index sources';

  @override
  String get enginePluginIndexUrl => 'Index URL';

  @override
  String get engineFieldHttpUrlHint => 'A URL starting with http:// or https://';

  @override
  String get enginePermissionNewChat => 'New chat permissions';

  @override
  String get engineAgentDefaultPreset => 'Default agent preset';

  @override
  String get engineProviderTitle => 'Provider';

  @override
  String get engineModelTitle => 'Model';

  @override
  String get engineFieldReasoningEffort => 'Thinking depth';

  @override
  String get engineGeneralShowCodingView => 'Show coding view';

  @override
  String get engineGeneralWorkDetails => 'Work details';

  @override
  String get engineFieldCompact => 'Compact';

  @override
  String get engineFieldStandard => 'Standard';

  @override
  String get engineFieldDetailed => 'Detailed';

  @override
  String get engineFieldVerbose => 'Verbose';

  @override
  String get engineGeneralCollapseTiming => 'When to collapse work details';

  @override
  String get engineGeneralOnCompletion => 'On completion';

  @override
  String get engineGeneralOnNewMessage => 'On new message';

  @override
  String get engineGeneralPerformanceUsage => 'Performance & usage';

  @override
  String get engineGeneralLinkOpening => 'Open links in';

  @override
  String get engineGeneralAppSidebar => 'App sidebar';

  @override
  String get engineGeneralDefaultBrowser => 'Default browser';

  @override
  String get engineGeneralBusySend => 'Send while AI is working';

  @override
  String get engineGeneralQueueSend => 'Queue';

  @override
  String get engineGeneralSteerSend => 'Steer';

  @override
  String get engineFieldTheme => 'Theme';

  @override
  String get engineFieldFontSize => 'Text size';

  @override
  String get engineFieldCodeFontSize => 'Code font size';

  @override
  String get engineFieldTerminalFontSize => 'Terminal font size';

  @override
  String get engineFieldTextFont => 'Text font';

  @override
  String get engineFieldCodeFont => 'Code font';

  @override
  String get engineFieldTerminalFont => 'Terminal font';

  @override
  String get engineFieldInterfaceLanguage => 'Interface language';

  @override
  String get engineFieldSecondsUnit => 's';

  @override
  String get engineFieldBytesUnit => 'bytes';

  @override
  String get engineFieldGreaterThanZero => 'Greater than 0';

  @override
  String get engineFieldEnterNumeric => 'Enter a number';

  @override
  String get engineFieldEnterInteger => 'Enter a whole number';

  @override
  String get engineFieldInvalidFormat => 'Invalid format';

  @override
  String get engineFieldAddress => 'Address';

  @override
  String get engineFieldToken => 'Token';

  @override
  String get engineFieldService => 'Service';

  @override
  String get engineFieldTimeout => 'Timeout';

  @override
  String get engineFieldQuantity => 'Count';

  @override
  String get engineFieldMaxUses => 'Max uses';

  @override
  String get engineFieldMaxRetries => 'Max retries';

  @override
  String get engineFieldConcurrency => 'Concurrency';

  @override
  String get engineFieldInterval => 'Interval';

  @override
  String get engineFieldPrompt => 'Prompt';

  @override
  String get engineFieldSystemPrompt => 'System prompt';

  @override
  String get engineFieldTemperature => 'Temperature';

  @override
  String get engineFieldDebugMode => 'Debug mode';

  @override
  String get engineFieldVerboseLogs => 'Verbose logs';

  @override
  String get engineFieldPath => 'Path';

  @override
  String get engineFieldCwd => 'Working directory';

  @override
  String get engineFieldCommand => 'Command';

  @override
  String get engineFieldArguments => 'Arguments';

  @override
  String get engineFieldEnvironment => 'Environment variables';

  @override
  String get engineFieldHeaders => 'Headers';

  @override
  String get engineFieldProxy => 'Proxy';

  @override
  String get engineFieldAuto => 'Auto';

  @override
  String get engineFieldEnabled => 'Enabled';

  @override
  String get engineFieldOn => 'On';

  @override
  String get engineFieldOff => 'Off';

  @override
  String get engineFieldLow => 'Low';

  @override
  String get engineFieldMedium => 'Medium';

  @override
  String get engineFieldHigh => 'High';

  @override
  String get engineFieldMax => 'Max';

  @override
  String get engineFieldNone => 'None';

  @override
  String get engineFieldModified => 'Modified';

  @override
  String get engineFieldLocked => 'Fixed by config file';

  @override
  String get engineFieldSharedWithModel => 'Shared with models';

  @override
  String get engineFieldNotConfigured => 'Not configured';

  @override
  String get engineFieldConfigured => 'Configured';

  @override
  String get engineSettingsMissing => 'This host has no such setting';

  @override
  String get engineSettingsPluginDisabled => 'Required plugin isn’t enabled';

  @override
  String get engineSettingsReadOnly => 'Engine settings are read-only';

  @override
  String get engineSubagentSavedUnavailable => 'Saved but currently unavailable';

  @override
  String get engineSubagentKeepOneModel => 'Keep at least one model';

  @override
  String get engineSubagentLimits => 'Limits';

  @override
  String get engineSubagentModelSelection => 'Model selection';

  @override
  String get engineSubagentPickFirstModel => 'Choose a model to apply';

  @override
  String get engineSubagentReadModelsFailed => 'Couldn’t load models';

  @override
  String get engineSubagentNoModels => 'No models available yet';

  @override
  String get engineSubagentConnectModel => 'Add provider';

  @override
  String get engineSearchDeepSeek => 'DeepSeek search';

  @override
  String get engineSearchNewApi => 'New search API';

  @override
  String get engineProviderDeleteBody =>
      'Deletes this provider and its API key. Chats using it will need another model.';

  @override
  String get engineProviderReadFailed => 'Couldn’t load providers';

  @override
  String get engineProviderGone => 'This provider is gone';

  @override
  String get engineProviderProtocol => 'Protocol';

  @override
  String get engineProviderEnterKey => 'Enter API key';

  @override
  String get engineProviderIssues => 'Issues';

  @override
  String get engineProviderRejectedConfig => 'The engine rejected some settings';

  @override
  String get engineProviderConnection => 'Connection';

  @override
  String get engineProviderHeaders => 'Request headers (optional)';

  @override
  String get engineProviderHeadersWarning =>
      'Headers are saved in plain text and aren’t redacted from logs. Use API Key or a credential reference for secrets.';

  @override
  String get engineProviderHeaderName => 'Name';

  @override
  String get engineProviderHeaderValue => 'Value';

  @override
  String get engineProviderHeaderAdd => 'Add header';

  @override
  String get engineProviderHeaderInvalidName => 'Use letters, digits, or HTTP token symbols only—no spaces or colons';

  @override
  String get engineProviderHeaderReserved => 'User-Agent is set by the engine; remove this header';

  @override
  String get engineProviderHeaderLocked => 'Managed by the engine; the existing setting is preserved';

  @override
  String get engineProviderHeaderDuplicate => 'Header names must be unique (case-insensitive)';

  @override
  String get engineProviderHeaderInvalidValue =>
      'Single-line Latin-1 text only—no line breaks or control characters (except tabs)';

  @override
  String get engineProviderDefaultUrl => 'Default URL';

  @override
  String get engineProviderKeyNotRequired => 'Not needed';

  @override
  String get engineProviderNoModels => 'No models yet';

  @override
  String get engineProviderWebConfigured => 'Configured in Web—view or delete only here';

  @override
  String get engineProviderDelete => 'Delete provider';

  @override
  String get engineProviderConfigFile => 'Provided by the engine config file. Can’t delete it here';

  @override
  String get engineProviderTesting => 'Testing';

  @override
  String get engineProviderTestConnection => 'Test connection';

  @override
  String get engineProviderKeyFirst => 'Enter an API key first';

  @override
  String get engineProviderNoDiscoveredModels => 'The service listed no models. Add them manually.';

  @override
  String get engineProviderNeedModel => 'Add at least one model';

  @override
  String get engineProviderEdit => 'Edit provider';

  @override
  String get engineProviderAdd => 'Add provider';

  @override
  String get engineProviderBasicInfo => 'Basic info';

  @override
  String get engineProviderNameHint => 'e.g. My gateway';

  @override
  String get engineProviderCompatibleProtocol => 'Compatible protocol';

  @override
  String get engineProviderKeepStoredKey => 'Saved. Leave blank to keep it';

  @override
  String get engineProviderSaving => 'Saving';

  @override
  String get engineProviderWaitingEngine => 'Waiting for engine';

  @override
  String get engineProviderFetchingModels => 'Fetching models';

  @override
  String get engineProviderFetchModels => 'Fetch models';

  @override
  String get engineProviderAddManually => 'Add manually';

  @override
  String get engineProviderManualModel => 'Add model manually';

  @override
  String get engineProviderModelId => 'Model ID';

  @override
  String get engineProviderSelectModels => 'Select models';

  @override
  String get engineProviderSearchModels => 'Search models';

  @override
  String get engineProviderDeselectAll => 'Deselect all';

  @override
  String get engineProviderSelectAll => 'Select all';

  @override
  String get engineProviderNoMatchingModels => 'No matching models';

  @override
  String get engineProviderAlreadyAdded => 'Added';

  @override
  String get engineProviderReady => 'Ready';

  @override
  String get engineProviderMissingKey => 'Missing API key';

  @override
  String get engineProviderMisconfigured => 'Invalid config';

  @override
  String get engineProviderInactive => 'Not enabled';

  @override
  String get engineProviderConfiguredInWeb => 'Configured in Web';

  @override
  String get engineProvidersTitle => 'Models';

  @override
  String get engineProvidersNotConnected => 'Not connected to the engine';

  @override
  String get engineProvidersStartEngine => 'Start the engine to add providers';

  @override
  String get engineProvidersUnsupported => 'Custom providers aren’t available right now';

  @override
  String get engineProvidersUnavailableBody =>
      'The host isn’t offering custom provider settings. Usually the model plugin didn’t start, for example because an imported model setting is invalid. It can also mean the host’s DSH is older than 0.2.1. Check the Plugins page for a plugin that failed to load, or restart the engine and try again.';

  @override
  String get engineProvidersNotConfiguredHere => 'Not configured on this host';

  @override
  String get engineProvidersSigningIn => 'Signing in…';

  @override
  String get engineProvidersSignInOrKey => 'Sign in or enter an API key';

  @override
  String get engineProvidersOfficial => 'Official';

  @override
  String get engineProvidersChatGptOfficial => 'Official ChatGPT subscription';

  @override
  String get engineSubscriptionReconnectAccount => 'Sign in to previous account';

  @override
  String get engineSubscriptionUseAnotherAccount => 'Use another account';

  @override
  String get engineSubscriptionPlanNotEnabled => 'This grant does not allow ChatGPT subscription models.';

  @override
  String get engineSubscriptionRevocationUnconfirmed =>
      'Signed out locally, but couldn’t confirm revocation with OpenAI.';

  @override
  String get engineProvidersSubscription => 'Subscriptions';

  @override
  String get engineProvidersCustom => 'Custom';

  @override
  String get engineProvidersCompatibleHint => 'OpenAI- and Anthropic-compatible services';

  @override
  String get engineProvidersReadOnly => 'Engine settings are read-only. Can’t add providers';

  @override
  String get engineSubscriptionSignOutBody => 'Its models will be removed from the model picker.';

  @override
  String get engineSubscriptionNoModels => 'No models';

  @override
  String get engineSubscriptionModelsFailed => 'Couldn’t load models';

  @override
  String get engineSubscriptionPreparing => 'Preparing…';

  @override
  String get engineSubscriptionCancelled => 'Sign-in cancelled';

  @override
  String get engineSubscriptionIncomplete => 'Sign-in incomplete';

  @override
  String get engineSubscriptionWaitingSignIn => 'Waiting for sign-in…';

  @override
  String get engineSubscriptionReopen => 'Reopen';

  @override
  String get engineSubscriptionCode => 'Verification code';

  @override
  String get engineSubscriptionWaitingVerification => 'Waiting for verification…';

  @override
  String get engineSubscriptionCopyCode => 'Copy code';

  @override
  String get engineSubscriptionOpenVerification => 'Open verification';

  @override
  String get engineSubscriptionPasteRedirect => 'Paste the redirected URL';

  @override
  String get engineSubscriptionPasteCode => 'Paste the authorization code';

  @override
  String get engineSubscriptionPasteHere => 'Paste here';

  @override
  String get engineSubscriptionConfirm => 'Confirm';

  @override
  String get engineSubscriptionTryAgain => 'Try again';

  @override
  String engineAccountWelcome(String name) {
    return 'Welcome, $name';
  }

  @override
  String engineLayerCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count levels', one: '1 level');
    return '$_temp0';
  }

  @override
  String engineFieldDefaultValue(String value) {
    return 'Default $value';
  }

  @override
  String engineFieldDefaultValueUnit(String value, String unit) {
    return 'Default $value $unit';
  }

  @override
  String engineFieldCurrentValue(String value) {
    return 'Current $value';
  }

  @override
  String engineFieldRemoveItem(String name) {
    return 'Remove $name';
  }

  @override
  String engineFieldAddItem(String item) {
    return 'Add $item';
  }

  @override
  String engineFieldItemIndex(int index) {
    return 'Item $index';
  }

  @override
  String engineFieldByteCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count bytes', one: '1 byte');
    return '$_temp0';
  }

  @override
  String engineFieldHours(String value) {
    return '$value h';
  }

  @override
  String engineFieldMinutes(String value) {
    return '$value min';
  }

  @override
  String engineFieldSeconds(String value) {
    return '$value s';
  }

  @override
  String engineFieldMilliseconds(String value) {
    return '$value ms';
  }

  @override
  String engineFieldPositiveMax(String max) {
    return 'Greater than 0, up to $max';
  }

  @override
  String engineFieldMin(String min) {
    return 'At least $min';
  }

  @override
  String engineFieldMaxBound(String max) {
    return 'At most $max';
  }

  @override
  String engineFieldBelowMin(String min) {
    return 'Must be at least $min';
  }

  @override
  String engineFieldAboveMax(String max) {
    return 'Must be at most $max';
  }

  @override
  String engineFieldMultiple(String step) {
    return 'Must be a multiple of $step';
  }

  @override
  String engineFieldMinCharacters(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'At least $count characters',
      one: 'At least 1 character',
    );
    return '$_temp0';
  }

  @override
  String engineFieldMaxCharacters(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'At most $count characters',
      one: 'At most 1 character',
    );
    return '$_temp0';
  }

  @override
  String engineSubagentUnavailableProvider(String provider) {
    return '$provider · Currently unavailable';
  }

  @override
  String engineProviderDeleteTitle(String name) {
    return 'Delete “$name”?';
  }

  @override
  String engineProviderDeleteFailed(String error) {
    return 'Couldn’t delete: $error';
  }

  @override
  String engineProviderModelCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Models · $count', one: 'Model · 1');
    return '$_temp0';
  }

  @override
  String engineProviderContext(String size) {
    return 'Context $size';
  }

  @override
  String engineProviderTestPassed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Connected · Listed $count models',
      one: 'Connected · Listed 1 model',
    );
    return '$_temp0';
  }

  @override
  String engineProviderCompletedUrl(String url) {
    return 'Completed as $url';
  }

  @override
  String engineProviderSaveFailed(String error) {
    return 'Couldn’t save: $error';
  }

  @override
  String engineProviderCandidateCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count total', one: '1 total');
    return '$_temp0';
  }

  @override
  String engineProviderAddModels(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Add $count models', one: 'Add 1 model');
    return '$_temp0';
  }

  @override
  String engineProviderModels(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count models', one: '1 model');
    return '$_temp0';
  }

  @override
  String engineProvidersSummary(int total, int ready) {
    String _temp0 = intl.Intl.pluralLogic(total, locale: localeName, other: '$total providers', one: '1 provider');
    return '$_temp0 · $ready ready';
  }

  @override
  String engineProvidersAccount(String name) {
    return 'Account · $name';
  }

  @override
  String engineProvidersSignedInAccount(String account) {
    return 'Signed in · $account';
  }

  @override
  String engineSubscriptionSignIn(String provider) {
    return 'Sign in to $provider';
  }

  @override
  String engineSubscriptionSignOutTitle(String provider) {
    return 'Sign out of $provider?';
  }

  @override
  String engineSubscriptionSignOutFailed(String error) {
    return 'Couldn’t sign out: $error';
  }

  @override
  String engineSubscriptionCodeSemantics(String code) {
    return 'Verification code $code';
  }

  @override
  String engineFieldItemCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count items', one: '1 item');
    return '$_temp0';
  }

  @override
  String engineFieldUseCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count times', one: '1 time');
    return '$_temp0';
  }

  @override
  String engineFieldResultCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count results', one: '1 result');
    return '$_temp0';
  }

  @override
  String engineFieldMinCharactersDecimal(String bound) {
    return 'At least $bound characters';
  }

  @override
  String engineFieldMaxCharactersDecimal(String bound) {
    return 'At most $bound characters';
  }

  @override
  String engineLayerValue(String value) {
    return '$value levels';
  }

  @override
  String engineFieldEnterPositiveRange(String max) {
    return 'Enter a number above 0, up to $max';
  }

  @override
  String engineFieldEnterBoundedRange(String min, String max) {
    return 'Enter a number from $min to $max';
  }

  @override
  String get engineModelTokenLimits => 'Token limits';

  @override
  String get engineModelContextLength => 'Context length';

  @override
  String get engineModelContextOverrideHint =>
      'Leave blank for the catalog default. Increasing it raises the limit for context usage and compaction.';

  @override
  String get engineModelMaxOutput => 'Max output';

  @override
  String engineModelDefaultSize(String size) {
    return 'Default $size';
  }

  @override
  String get engineModelCapabilities => 'Capabilities';

  @override
  String get engineModelInputType => 'Input';

  @override
  String get engineModelInputText => 'Text';

  @override
  String get engineModelInputTextImage => 'Text + image';

  @override
  String get engineModelThinking => 'Thinking';

  @override
  String get engineModelVision => 'Vision';

  @override
  String get engineModelLevels => 'Available levels';

  @override
  String get engineModelNeedLevel => 'Pick at least one level';

  @override
  String get engineFieldEditOnWeb => 'Edit this item on the web';

  @override
  String get engineSettingsHostChanged => 'The host changed. Reopen these settings to edit.';

  @override
  String get engineSecretTargetChanged => 'This field changed. Reopen it to edit.';

  @override
  String engineSettingsGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count settings', one: '1 setting');
    return '$_temp0';
  }

  @override
  String get engineGeneralFoldedReplies => 'Replies after collapse';

  @override
  String get engineGeneralFoldedAll => 'All replies';

  @override
  String get engineGeneralFoldedFinal => 'Final answer only';

  @override
  String get engineGeneralParallelUploads => 'Files uploaded at once';

  @override
  String get enginePersonaTitle => 'Persona';

  @override
  String get enginePersonaPrefix => 'Persona prefix';

  @override
  String get enginePersonaSuffix => 'Persona suffix';

  @override
  String get enginePersonaFooter =>
      'Added at the very start and end of the system prompt, from the next turn. Double braces reference a variable; a misspelt one fails the turn.';

  @override
  String get engineActionCards => 'Personalized recommendations';

  @override
  String get engineActionCardsHint => 'Cards below answers';

  @override
  String get featuresCordisSubtitle => 'Dynamic plugins · Cleared when the engine restarts';

  @override
  String get featuresCordisUnavailable => 'Cordis isn’t available here';

  @override
  String get featuresCordisRemoteUnavailable => 'Unavailable over DSH Remote';

  @override
  String get featuresCordisReadFailed => 'Couldn’t load plugins';

  @override
  String get featuresCordisEmpty => 'No dynamic plugins yet';

  @override
  String get featuresCordisEmptyHint => 'Plugins appear here once created';

  @override
  String get featuresCurrentChat => 'Current chat';

  @override
  String get featuresOtherChats => 'Other chats';

  @override
  String featuresPresetDefaultSet(String name) {
    return 'New chats will use “$name”';
  }

  @override
  String get featuresPresetDefaultFailed => 'Couldn’t set as default';

  @override
  String featuresPresetDeleteTitle(String name) {
    return 'Delete “$name”?';
  }

  @override
  String get featuresPresetDeleteHint => 'It won’t be available for new chats. Existing chats stay as they are.';

  @override
  String get featuresDeleted => 'Deleted';

  @override
  String get featuresDeleteFailed => 'Couldn’t delete';

  @override
  String get featuresPresetAlreadyDefault => 'Default for new chats';

  @override
  String get featuresPresetSetDefault => 'Use for new chats';

  @override
  String get featuresPresetViewConfig => 'View configuration';

  @override
  String get featuresPresetDuplicate => 'Duplicate preset';

  @override
  String get featuresPresetDefaultDeleteHint => 'Set another preset as the default for new chats first';

  @override
  String get featuresAgentPresets => 'Agent presets';

  @override
  String get featuresAgentPresetsSubtitle => 'Tools and behavior for new chats';

  @override
  String get featuresNew => 'New';

  @override
  String get featuresPresetsReadFailed => 'Couldn’t load agent presets';

  @override
  String get featuresLoadFailed => 'Couldn’t load';

  @override
  String get featuresNewChatDefault => 'Default for new chats';

  @override
  String get featuresEmptyDocument => '(Empty)';

  @override
  String get featuresReadFailed => 'Couldn’t read';

  @override
  String featuresTodayTime(String time) {
    return 'Today $time';
  }

  @override
  String featuresTomorrowTime(String time) {
    return 'Tomorrow $time';
  }

  @override
  String featuresYesterdayTime(String time) {
    return 'Yesterday $time';
  }

  @override
  String featuresScheduleSummaryNext(String rule, String time) {
    return '$rule · Next $time';
  }

  @override
  String get featuresEnded => 'Ended';

  @override
  String featuresScheduleSummaryEnded(String time) {
    return 'Ended · Ran $time';
  }

  @override
  String featuresJobElapsed(String span) {
    return 'Running for $span';
  }

  @override
  String featuresJobDuration(String span) {
    return 'Took $span';
  }

  @override
  String get featuresPermissionReadOnly => 'Read only';

  @override
  String get featuresPermissionWorkspaceWrite => 'Workspace write';

  @override
  String get featuresPermissionFullAccess => 'Full access';

  @override
  String get featuresPermissionAutoReview => 'Auto review';

  @override
  String get featuresPermissionCustom => 'Custom';

  @override
  String get featuresPermissionReadOnlyHint => 'View files without changing them';

  @override
  String get featuresPermissionWorkspaceWriteHint => 'Edit workspace files; ask before going beyond';

  @override
  String get featuresPermissionFullAccessHint => 'Run without asking';

  @override
  String get featuresPermissionAutoReviewHint => 'The model reviews each action and asks when unsure';

  @override
  String get featuresPresetStandard => 'Standard mode';

  @override
  String get featuresPresetPtc => 'PTC mode';

  @override
  String get featuresPresetMinimal => 'Minimal mode';

  @override
  String get featuresPresetCreator => 'Creator mode';

  @override
  String get featuresPresetStandardDescription => 'Code, files, and research for most tasks';

  @override
  String get featuresPresetPtcDescription => 'Batch tool calls, then filter, analyze, and summarize';

  @override
  String get featuresPresetMinimalDescription => 'Terminal and image viewing only, for testing and comparison';

  @override
  String get featuresPresetCreatorDescription => 'Have the agent write plugins to customize DSH';

  @override
  String featuresHostUnreachable(String name) {
    return 'Can’t connect to “$name”';
  }

  @override
  String featuresHostConnecting(String name) {
    return 'Connecting to “$name”…';
  }

  @override
  String get featuresJobs => 'Background jobs';

  @override
  String get featuresJobsSubtitle => 'Cleared when the engine restarts';

  @override
  String get featuresJobsReadFailed => 'Couldn’t load background jobs';

  @override
  String get featuresJobsEmpty => 'No background jobs';

  @override
  String get featuresJobsEmptyHint => 'Commands such as dev servers appear here';

  @override
  String featuresJobsEndedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Ended · $count', one: 'Ended · 1');
    return '$_temp0';
  }

  @override
  String get featuresJobStopTitle => 'Stop this job?';

  @override
  String get featuresJobAlreadyEnded => 'This job has already ended';

  @override
  String get featuresJobStopFailed => 'Couldn’t stop';

  @override
  String get featuresJobOutput => 'Job output';

  @override
  String get featuresOutput => 'Output';

  @override
  String featuresJobRecentLines(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Last $count lines', one: 'Last 1 line');
    return '$_temp0';
  }

  @override
  String get featuresJobOutputSubject => 'DSH job output';

  @override
  String get featuresJobOutputReadFailed => 'Couldn’t read output';

  @override
  String get featuresJobOutputWaiting => 'Waiting for output…';

  @override
  String get featuresJobOutputEmpty => 'No output';

  @override
  String get featuresPermissionAutoTitle => 'Turn on Auto review?';

  @override
  String get featuresPermissionAutoWarning => 'The model decides whether to allow each action. It may get it wrong.';

  @override
  String get featuresSwitchFailed => 'Couldn’t switch';

  @override
  String get featuresPermissions => 'Permissions';

  @override
  String get featuresPermissionsSubtitle => 'Choose when to ask before running commands or editing files';

  @override
  String get featuresPermissionsReadFailed => 'Couldn’t load permissions';

  @override
  String get featuresPermissionCustomHint => 'Choosing a preset replaces your custom permissions';

  @override
  String get featuresModuleInstructions => 'Workspace instructions';

  @override
  String get featuresModuleTime => 'Time awareness';

  @override
  String get featuresModuleBash => 'Bash command tool';

  @override
  String get featuresModulePersistentBash => 'Persistent Bash tool';

  @override
  String get featuresModulePowerShell => 'PowerShell command tool';

  @override
  String get featuresModuleFiles => 'File read/write tool';

  @override
  String get featuresModuleFileSearch => 'File search tool';

  @override
  String get featuresModuleJobs => 'Background job tool';

  @override
  String get featuresModuleSchedule => 'Automation tool';

  @override
  String get featuresModuleLocalSkills => 'Local skill loading';

  @override
  String get featuresModuleSkillTool => 'Skill loading tool';

  @override
  String get featuresModuleGoalCommand => 'Goal management command';

  @override
  String get featuresModuleGoalTool => 'Goal management tool';

  @override
  String get featuresModulePlan => 'Plan mode';

  @override
  String get featuresModuleCompaction => 'Context compaction';

  @override
  String get featuresModuleCompactCommand => 'Context compaction command';

  @override
  String get featuresModuleAskUser => 'Ask user tool';

  @override
  String get featuresModuleTodo => 'Todo list tool';

  @override
  String get featuresModuleWeb => 'Web search and fetch tool';

  @override
  String get featuresModulePresent => 'File delivery tool';

  @override
  String get featuresModuleCordis => 'Plugin API lookup tool';

  @override
  String get featuresModuleSubagent => 'Subagent delegation tool';

  @override
  String get featuresModuleSubagentControl => 'Subagent control tool';

  @override
  String get featuresModuleWorkflow => 'Workflow tool';

  @override
  String get featuresModulePluginManager => 'Plugin management tool';

  @override
  String get featuresModulePluginMarket => 'Plugin marketplace tool';

  @override
  String get featuresModuleToolCalls => 'Tool call style';

  @override
  String get featuresModuleTerminal => 'Persistent terminal service';

  @override
  String get featuresModulePersona => 'Agent persona';

  @override
  String get featuresGroupDelegation => 'Subagent delegation';

  @override
  String get featuresGroupTerminal => 'Persistent terminal';

  @override
  String get featuresPresetIdRequired => 'Enter an ID';

  @override
  String get featuresPresetIdLength => 'Up to 40 characters';

  @override
  String get featuresPresetIdFormat => 'Use lowercase letters, numbers, and hyphens';

  @override
  String get featuresPresetIdTaken => 'This ID is already in use';

  @override
  String featuresPresetCopyName(String name) {
    return '$name copy';
  }

  @override
  String get featuresPresetBasedOn => 'Based on';

  @override
  String get featuresNameRequired => 'Enter a name';

  @override
  String get featuresCreatorOpenFailed => 'Couldn’t open Creator mode';

  @override
  String get featuresPresetNameHint => 'For example: Code review';

  @override
  String get featuresPresetId => 'ID';

  @override
  String get featuresPresetIdHint => 'Lowercase letters, numbers, and hyphens';

  @override
  String get featuresPresetDescription => 'Description';

  @override
  String get featuresPresetDescriptionHint => 'Describe what it’s for in one sentence';

  @override
  String get featuresPresetConfigReadFailed => 'Couldn’t load preset configuration';

  @override
  String get featuresPresetCreateTitle => 'New agent preset';

  @override
  String get featuresPresetDuplicateTitle => 'Duplicate agent preset';

  @override
  String get featuresPresetEditTitle => 'Edit agent preset';

  @override
  String get featuresCreatorOpening => 'Opening Creator mode';

  @override
  String get featuresWaitingEngine => 'Waiting for the engine';

  @override
  String get featuresCreatorUnavailable => 'Creator mode unavailable';

  @override
  String get featuresPresetStartUpdate => 'Start updating';

  @override
  String get featuresPresetStartCreate => 'Start creating';

  @override
  String get featuresPresetSystemPrompt => 'System prompt';

  @override
  String get featuresPresetSystemPromptHint => 'Who you are and how you work';

  @override
  String get featuresPresetReplaceSystemPrompt => 'Replace the full system prompt';

  @override
  String get featuresPresetTools => 'Tools';

  @override
  String get featuresSkills => 'Skills';

  @override
  String get featuresPresetContextModes => 'Context and modes';

  @override
  String get featuresCronMinute => 'Minutes';

  @override
  String get featuresCronHour => 'Hours';

  @override
  String get featuresDate => 'Date';

  @override
  String get featuresCronMonth => 'Month';

  @override
  String get featuresCronWeekday => 'Day of week';

  @override
  String get featuresCronRequired => 'Enter a 5-field Cron expression';

  @override
  String get featuresCronWhitespace => 'No leading or trailing spaces';

  @override
  String featuresCronFieldCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Expected 5 fields, got $count',
      one: 'Expected 5 fields, got 1',
    );
    return '$_temp0';
  }

  @override
  String featuresCronInvalidField(int index, String name) {
    return 'Field $index ($name) is invalid';
  }

  @override
  String get featuresWeekdayMon => 'Mon';

  @override
  String get featuresWeekdayTue => 'Tue';

  @override
  String get featuresWeekdayWed => 'Wed';

  @override
  String get featuresWeekdayThu => 'Thu';

  @override
  String get featuresWeekdayFri => 'Fri';

  @override
  String get featuresWeekdaySat => 'Sat';

  @override
  String get featuresWeekdaySun => 'Sun';

  @override
  String get featuresMonthJan => 'January';

  @override
  String get featuresMonthFeb => 'February';

  @override
  String get featuresMonthMar => 'March';

  @override
  String get featuresMonthApr => 'April';

  @override
  String get featuresMonthMay => 'May';

  @override
  String get featuresMonthJun => 'June';

  @override
  String get featuresMonthJul => 'July';

  @override
  String get featuresMonthAug => 'August';

  @override
  String get featuresMonthSep => 'September';

  @override
  String get featuresMonthOct => 'October';

  @override
  String get featuresMonthNov => 'November';

  @override
  String get featuresMonthDec => 'December';

  @override
  String featuresWeekdayName(String day) {
    return '$day';
  }

  @override
  String featuresCronWeekdayRange(String first, String last) {
    return '$first–$last';
  }

  @override
  String featuresCronEveryDay(String months) {
    return 'Every day$months';
  }

  @override
  String featuresCronMonthDays(String days, String months) {
    return 'Monthly on $days$months';
  }

  @override
  String featuresCronMonthDaysAndWeekdays(String days, String weekdays, String months) {
    return 'Monthly on $days, if $weekdays$months';
  }

  @override
  String featuresCronMonthDaysOrWeekdays(String days, String weekdays, String months) {
    return 'Monthly on $days or $weekdays$months';
  }

  @override
  String featuresCronHourRange(String first, String last) {
    return '$first to $last';
  }

  @override
  String get featuresEveryMinute => 'Every minute';

  @override
  String featuresCronEveryMinutes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Every $count minutes',
      one: 'Every minute',
    );
    return '$_temp0';
  }

  @override
  String get featuresEveryHour => 'Every hour';

  @override
  String featuresCronHourlyMinutes(String minutes) {
    return 'At minute $minutes of every hour';
  }

  @override
  String featuresCronHoursEveryMinute(String hours) {
    return 'Every minute during hour $hours';
  }

  @override
  String featuresCronHoursEveryMinutes(String hours, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Every $count minutes during hour $hours',
      one: 'Every minute during hour $hours',
    );
    return '$_temp0';
  }

  @override
  String featuresCronEveryHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Every $count hours', one: 'Every hour');
    return '$_temp0';
  }

  @override
  String featuresCronHoursMinutes(String hours, String minutes) {
    return 'At minute $minutes during hour $hours';
  }

  @override
  String get featuresRepeatDaily => 'Daily';

  @override
  String get featuresRepeatWeekdays => 'Weekdays';

  @override
  String get featuresRepeatWeekly => 'Weekly';

  @override
  String get featuresRepeatMonthly => 'Monthly';

  @override
  String get featuresRepeatInterval => 'Interval';

  @override
  String get featuresRepeatOnce => 'Once';

  @override
  String get featuresRepeatAdvanced => 'Advanced';

  @override
  String get featuresRepeatCustom => 'Custom';

  @override
  String get featuresIntervalSeconds => 'Seconds';

  @override
  String get featuresZoneUnavailable => 'Time zone unavailable';

  @override
  String get featuresChooseDay => 'Choose at least one day';

  @override
  String get featuresIntervalMinimum => 'Interval must be at least 1';

  @override
  String get featuresMinimumMinute => 'At least 1 minute';

  @override
  String get featuresTimeDoesNotExist => 'This time doesn’t exist in this time zone';

  @override
  String get featuresChooseFutureTime => 'Choose a future time';

  @override
  String get featuresCronNeverRuns => 'This expression never runs';

  @override
  String featuresRuleDaily(String time) {
    return 'Daily at $time';
  }

  @override
  String featuresRuleWeekdays(String time) {
    return 'Weekdays at $time';
  }

  @override
  String featuresRuleWeekends(String time) {
    return 'Weekends at $time';
  }

  @override
  String featuresRuleWeekly(String days, String time) {
    return 'Every $days at $time';
  }

  @override
  String featuresRuleMonthly(String days, String time) {
    return 'Monthly on $days at $time';
  }

  @override
  String get featuresRepeat => 'Repeat';

  @override
  String get featuresChat => 'Chat';

  @override
  String get featuresWorkspace => 'Workspace';

  @override
  String get featuresInstructionRequired => 'Enter instructions';

  @override
  String featuresScheduleSaveError(String reason) {
    return 'Couldn’t save: $reason';
  }

  @override
  String featuresScheduleCreateError(String reason) {
    return 'Couldn’t create: $reason';
  }

  @override
  String get featuresScheduleNameHint => 'For example: Daily standup reminder';

  @override
  String get featuresScheduleInstruction => 'Instructions';

  @override
  String get featuresScheduleInstructionHint => 'For example: Summarize yesterday’s commits for me';

  @override
  String get featuresScheduleRunTime => 'Run time';

  @override
  String get featuresScheduleOpenChat => 'View chat';

  @override
  String get featuresScheduleEditTitle => 'Edit automation';

  @override
  String get featuresScheduleCreateTitle => 'New automation';

  @override
  String get featuresScheduleSaving => 'Saving';

  @override
  String get featuresScheduleCreating => 'Creating in chat';

  @override
  String get featuresTime => 'Time';

  @override
  String get featuresNotSelected => 'Not selected';

  @override
  String featuresMonthDaysLabel(String days) {
    return 'Day $days';
  }

  @override
  String get featuresTimeZone => 'Time zone';

  @override
  String get featuresScheduleRunLocation => 'Run in';

  @override
  String get featuresJustCreatedChat => 'Just-created chat';

  @override
  String get featuresModel => 'Model';

  @override
  String get featuresRequestRefused => 'The engine didn’t accept this request';

  @override
  String get featuresScheduleNotFound => 'This automation no longer exists';

  @override
  String get featuresScheduleEndedError => 'This automation has ended and can’t be edited';

  @override
  String get featuresScheduleConflict => 'This automation just changed. Go back and try again.';

  @override
  String get featuresScheduleInvalidPrompt => 'Enter a name and instructions. Names can have up to 120 characters.';

  @override
  String get featuresScheduleInvalidTime => 'Invalid run time';

  @override
  String get featuresScheduleIntervalTooShort => 'Interval must be at least 1 minute';

  @override
  String get featuresScheduleTimeOutOfRange => 'Time is out of range';

  @override
  String get featuresScheduleSubagentError => 'This chat can’t receive automations';

  @override
  String get featuresEvery => 'Every';

  @override
  String get featuresCronExpression => 'Cron expression';

  @override
  String get featuresCronFieldGuide => 'Min  Hour  Day  Month  Weekday';

  @override
  String featuresZoneTimeSuffix(String city) {
    return ' ($city time)';
  }

  @override
  String get featuresScheduleNextLocal => 'Next runs (this phone’s time)';

  @override
  String get featuresScheduleNext => 'Next runs';

  @override
  String featuresMonthDayChoice(int day) {
    return 'Day $day';
  }

  @override
  String get featuresZonesCommon => 'Common';

  @override
  String get featuresZonesAll => 'All';

  @override
  String get featuresZoneSearchHint => 'Search cities, time zones, or UTC offsets';

  @override
  String get featuresZonesNoMatch => 'No matching time zones';

  @override
  String get featuresZoneUTC => 'Coordinated Universal Time';

  @override
  String get featuresZoneShanghai => 'Shanghai';

  @override
  String get featuresZoneUrumqi => 'Urumqi';

  @override
  String get featuresZoneHongKong => 'Hong Kong';

  @override
  String get featuresZoneMacau => 'Macau';

  @override
  String get featuresZoneTaipei => 'Taipei';

  @override
  String get featuresZoneTokyo => 'Tokyo';

  @override
  String get featuresZoneSeoul => 'Seoul';

  @override
  String get featuresZoneSingapore => 'Singapore';

  @override
  String get featuresZoneKualaLumpur => 'Kuala Lumpur';

  @override
  String get featuresZoneBangkok => 'Bangkok';

  @override
  String get featuresZoneHoChiMinh => 'Ho Chi Minh City';

  @override
  String get featuresZoneJakarta => 'Jakarta';

  @override
  String get featuresZoneManila => 'Manila';

  @override
  String get featuresZoneKolkata => 'Kolkata';

  @override
  String get featuresZoneDubai => 'Dubai';

  @override
  String get featuresZoneJerusalem => 'Jerusalem';

  @override
  String get featuresZoneLondon => 'London';

  @override
  String get featuresZoneDublin => 'Dublin';

  @override
  String get featuresZoneLisbon => 'Lisbon';

  @override
  String get featuresZoneParis => 'Paris';

  @override
  String get featuresZoneBerlin => 'Berlin';

  @override
  String get featuresZoneMadrid => 'Madrid';

  @override
  String get featuresZoneRome => 'Rome';

  @override
  String get featuresZoneAmsterdam => 'Amsterdam';

  @override
  String get featuresZoneZurich => 'Zurich';

  @override
  String get featuresZoneStockholm => 'Stockholm';

  @override
  String get featuresZoneWarsaw => 'Warsaw';

  @override
  String get featuresZoneAthens => 'Athens';

  @override
  String get featuresZoneIstanbul => 'Istanbul';

  @override
  String get featuresZoneMoscow => 'Moscow';

  @override
  String get featuresZoneCairo => 'Cairo';

  @override
  String get featuresZoneJohannesburg => 'Johannesburg';

  @override
  String get featuresZoneLagos => 'Lagos';

  @override
  String get featuresZoneNewYork => 'New York';

  @override
  String get featuresZoneToronto => 'Toronto';

  @override
  String get featuresZoneChicago => 'Chicago';

  @override
  String get featuresZoneDenver => 'Denver';

  @override
  String get featuresZonePhoenix => 'Phoenix';

  @override
  String get featuresZoneLosAngeles => 'Los Angeles';

  @override
  String get featuresZoneVancouver => 'Vancouver';

  @override
  String get featuresZoneAnchorage => 'Anchorage';

  @override
  String get featuresZoneMexicoCity => 'Mexico City';

  @override
  String get featuresZoneBogota => 'Bogota';

  @override
  String get featuresZoneLima => 'Lima';

  @override
  String get featuresZoneSantiago => 'Santiago';

  @override
  String get featuresZoneSaoPaulo => 'Sao Paulo';

  @override
  String get featuresZoneBuenosAires => 'Buenos Aires';

  @override
  String get featuresZoneHonolulu => 'Honolulu';

  @override
  String get featuresZoneAuckland => 'Auckland';

  @override
  String get featuresZoneSydney => 'Sydney';

  @override
  String get featuresZoneMelbourne => 'Melbourne';

  @override
  String get featuresZoneBrisbane => 'Brisbane';

  @override
  String get featuresZonePerth => 'Perth';

  @override
  String get featuresScheduleCreated => 'Created';

  @override
  String get featuresSchedulesReadFailed => 'Couldn’t load automations';

  @override
  String get featuresSchedulesEmpty => 'No automations yet';

  @override
  String get featuresSchedulesEmptyHint => 'Send to a chat and run automatically at the scheduled time';

  @override
  String get featuresScheduleNewTask => 'New automation';

  @override
  String get featuresSchedulesNoMatch => 'No matching automations';

  @override
  String get featuresSchedulesNoActive => 'No active automations';

  @override
  String get featuresSchedulesNoEnded => 'No ended automations';

  @override
  String get featuresSchedules => 'Automations';

  @override
  String get featuresSchedulesSubtitle => 'Send to the original chat at the scheduled time';

  @override
  String get featuresSchedulesSearch => 'Search automations';

  @override
  String featuresSchedulesAllCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'All $count', one: 'All 1');
    return '$_temp0';
  }

  @override
  String get featuresScheduleUntitled => 'Untitled automation';

  @override
  String get featuresScheduleSent => 'Sent to chat';

  @override
  String get featuresView => 'View';

  @override
  String get featuresSendFailed => 'Couldn’t send';

  @override
  String get featuresScheduleDeleteTitle => 'Delete this automation?';

  @override
  String get featuresScheduleDeleteHint =>
      'Future runs will stop and run history will be deleted. The original chat stays as it is.';

  @override
  String get featuresScheduleDeleted => 'Automation deleted';

  @override
  String get featuresScheduleActive => 'Active';

  @override
  String get featuresScheduleRun => 'Run';

  @override
  String get featuresScheduleNextRun => 'Next';

  @override
  String get featuresScheduleLastRun => 'Last';

  @override
  String get featuresScheduleRule => 'Rule';

  @override
  String get featuresScheduleLinkedChat => 'Linked chat';

  @override
  String get featuresScheduleChatDeleted => 'Chat deleted';

  @override
  String get featuresScheduleEdit => 'Edit automation';

  @override
  String get featuresScheduleRunNow => 'Run now';

  @override
  String get featuresScheduleHistory => 'Run history';

  @override
  String get featuresScheduleNeverRun => 'No runs yet';

  @override
  String get featuresScheduleHistoryUnavailable => 'History unavailable';

  @override
  String get featuresScheduleHistoryReadFailed => 'Couldn’t load run history';

  @override
  String get featuresScheduleDelete => 'Delete automation';

  @override
  String featuresExportSavedTo(String path) {
    return 'Saved to $path';
  }

  @override
  String get featuresExportTitle => 'Export chat logs';

  @override
  String get featuresExportSubtitle => 'A ZIP for feedback or backup';

  @override
  String get featuresExportUnavailable => 'Can’t export over this connection';

  @override
  String get featuresExportRemoteHint =>
      'Logs aren’t available over DSH Remote. Export them from DSH Web on your computer.';

  @override
  String get featuresExportShareHint => 'Attach to feedback or send to yourself';

  @override
  String get featuresExportSaveDownloads => 'Save to Downloads';

  @override
  String get featuresExportDownloadsHint => 'Save in Downloads/DSH-Go';

  @override
  String get featuresExportContents => 'All records and attachments from this chat and its subagents';

  @override
  String get featuresSkillUseHere => 'Use in chat';

  @override
  String get featuresSkillUseNew => 'New chat';

  @override
  String get featuresSkillsCallHint => 'Type /skill-name to use';

  @override
  String get featuresSkillsReadFailed => 'Couldn’t load skills';

  @override
  String get featuresSkillsEmpty => 'No skills in this chat yet';

  @override
  String get featuresSkillsEmptyHint => 'Skills in .dsh/skills appear here';

  @override
  String get featuresSkillsSourceHint => 'From the project’s and ~/.dsh skills folders';

  @override
  String featuresSkillUsage(String usage) {
    return 'For: $usage';
  }

  @override
  String get featuresSkillManual => 'Manual only';

  @override
  String featuresArtifactsSemantic(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Output files, $count files, view all',
      one: 'Output files, 1 file, view all',
    );
    return '$_temp0';
  }

  @override
  String get featuresArtifactsTitle => 'Output files';

  @override
  String featuresArtifactsAllCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'All $count', one: 'All 1');
    return '$_temp0';
  }

  @override
  String featuresArtifactsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count files', one: '1 file');
    return '$_temp0';
  }

  @override
  String get featuresArtifactsNoFiles => 'No files yet';

  @override
  String featuresArtifactsTotal(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files · Delivered and generated',
      one: '1 file · Delivered and generated',
    );
    return '$_temp0';
  }

  @override
  String get featuresArtifactsEmpty => 'No output files yet';

  @override
  String get featuresArtifactsEmptyHint => 'Files delivered or generated by AI appear here';

  @override
  String get featuresListSeparator => ', ';

  @override
  String featuresErrorReason(String title, String reason) {
    return '$title: $reason';
  }

  @override
  String featuresYearDate(int year, String date) {
    return '$date, $year';
  }

  @override
  String featuresDateWeekdayTime(String date, String week, String time) {
    return '$week, $date $time';
  }

  @override
  String featuresDateWeekday(String date, String day) {
    return '$day, $date';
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
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Every $count seconds',
      one: 'Every second',
    );
    return '$_temp0';
  }

  @override
  String featuresRuleIntervalMinutes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Every $count minutes',
      one: 'Every minute',
    );
    return '$_temp0';
  }

  @override
  String featuresRuleIntervalHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Every $count hours', one: 'Every hour');
    return '$_temp0';
  }

  @override
  String featuresSchedulesActiveCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Active $count', one: 'Active 1');
    return '$_temp0';
  }

  @override
  String featuresSchedulesEndedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Ended $count', one: 'Ended 1');
    return '$_temp0';
  }

  @override
  String featuresScheduleRetention(int days, int count) {
    String _temp0 = intl.Intl.pluralLogic(days, locale: localeName, other: 'Last $days days', one: 'Last 1 day');
    String _temp1 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'up to $count entries',
      one: 'up to 1 entry',
    );
    return '$_temp0, $_temp1';
  }

  @override
  String featuresScheduleRetentionUnknown(int days) {
    String _temp0 = intl.Intl.pluralLogic(days, locale: localeName, other: 'Last $days days', one: 'Last 1 day');
    return '$_temp0, entry limit unavailable';
  }

  @override
  String featuresArtifactsDeliveredTurn(int turn) {
    return 'Turn $turn · Delivered';
  }

  @override
  String featuresArtifactsGeneratedTurn(int turn) {
    return 'Turn $turn · Generated';
  }

  @override
  String featuresPresetCreateRequest(String name, String id, String directory) {
    return 'Create agent preset “$name” ($id): Write these two files verbatim in the workspace, then use plugin_manager’s install_bundle to install the `$directory` directory. Do only this.\n\n';
  }

  @override
  String featuresPresetUpdateRequest(String name, String id, String replacing, String directory) {
    return 'Update agent preset “$name” ($id): Write these two files verbatim in the workspace. Use plugin_manager to remove bundle `$replacing`, then use install_bundle to install the `$directory` directory. Do only this.\n\n';
  }

  @override
  String featuresZoneThisPhone(String city) {
    return '$city · This phone';
  }

  @override
  String get featuresPermissionResetHint => 'The new-chat default is no longer valid';

  @override
  String get featuresPermissionResetDefault => 'Restore default';

  @override
  String get feelSection => 'Sounds & haptics';

  @override
  String get feelHaptics => 'Haptic feedback';

  @override
  String get feelHapticsHint =>
      'A light tap when you press or switch; done, waiting for your OK, a question and an error each have their own rhythm';

  @override
  String get feelStreamHaptics => 'Haptics while replying';

  @override
  String get feelStreamHapticsHint =>
      'Felt as a reply comes in: words faintly, a new paragraph a little firmer, code crisper, a tap as each tool starts and returns';

  @override
  String get feelStreamHapticsCoarse =>
      'This phone\'s vibration motor can\'t play faint beats in quick succession without them blurring into a buzz, so it keeps to taps, switches and outcomes';

  @override
  String get feelSounds => 'UI sounds';

  @override
  String get feelSoundsHint =>
      'Short sounds when you send, when a reply finishes or you stop it, when something waits for your OK, for questions, errors, switches, long presses, voice and switching modes. They follow the media volume (the volume keys set it in the app) and stay quiet while the phone is on silent or vibrate';

  @override
  String get feelSoundsHintIos =>
      'Short sounds when you send, when a reply finishes or you stop it, when something waits for your OK, for questions, errors, switches, long presses, voice and switching modes. They follow the ringer volume and stay quiet in silent mode';

  @override
  String get feelLaunchSound => 'Launch sound';

  @override
  String get feelLaunchSoundHint => 'A short sound with the launch screen when the app opens';

  @override
  String get searchKwFeelHaptics => 'vibration,vibrate,haptics,taptic,touch feedback';

  @override
  String get searchKwFeelSounds => 'sound,sounds,sound effects,chime,audio,silent,volume,media volume,ringer';

  @override
  String get searchKwFeelLaunchSound => 'launch sound,startup sound,splash,launch screen,chime';

  @override
  String get fileImageName => 'image';

  @override
  String get fileSharedText => 'Shared text.txt';

  @override
  String get fileChatFallback => 'chat';

  @override
  String get fileUploadToHost => 'Send files to the computer';

  @override
  String get fileUploadToHostHint => 'Into this conversation’s workspace on the computer, uncompressed';

  @override
  String fileUploadProgress(int done, int total, String name) {
    return 'Sending $done/$total: $name';
  }

  @override
  String fileUploadDone(String names) {
    return 'Sent to the computer: $names';
  }

  @override
  String get fileUploadFailed => 'Couldn’t send to the computer';

  @override
  String get fileSharingTitle => 'Ubuntu directory sharing';

  @override
  String get fileSharingWorkspaceTitle => 'Share workspace directory';

  @override
  String get fileSharingWorkspaceHint =>
      'Let external file managers or apps read and write /root/workspace while the engine runs.';

  @override
  String get fileSharingWorkspaceActive => 'Enabled: SAF-compatible apps can access /root/workspace.';

  @override
  String get fileSharingRootMaintenanceTitle => 'Ubuntu rootfs (maintenance mode)';

  @override
  String get fileSharingRootMaintenanceHint =>
      'Advanced: stops the engine and locks startup so file managers can repair system libraries or config in rootfs.';

  @override
  String get fileSharingRootMaintenanceActive =>
      'Maintenance mode active: engine startup is locked. Turn off when done.';

  @override
  String get fileSharingOpenFilesTitle => 'Open in file manager';

  @override
  String get fileSharingOpenFilesHint => 'Exposed via Android SAF only; this directory will not appear over USB (MTP).';

  @override
  String get fileSharingWorking => 'Working…';

  @override
  String get fileSharingEnableRootTitle => 'Turn on Ubuntu rootfs maintenance mode?';

  @override
  String get fileSharingEnableRootBody =>
      'This stops Ubuntu and the DSH engine completely and locks engine startup so external edits won\'t collide with a running container.\n\nThe full rootfs (including system libraries, scripts, and config) will be exposed to SAF file managers you authorize. Turn maintenance mode off right after repairs to resume starting the engine.';

  @override
  String get fileSharingEnableRootConfirm => 'Stop engine and enable';

  @override
  String get fileSharingDisableRootTitle => 'Turn off maintenance mode and resume';

  @override
  String get fileSharingBannerTitle => 'Ubuntu rootfs maintenance mode is on';

  @override
  String get fileSharingBannerBody =>
      'Engine startup is locked while rootfs is exposed to external file managers. Turn it off once repairs are done.';

  @override
  String get fileSharingBannerOpen => 'Mount guide';

  @override
  String get fileSharingBannerExitAndStart => 'Exit and start engine';

  @override
  String get fileSharingBannerExitOnly => 'Exit maintenance';

  @override
  String get fileSharingMountGuideTitle => 'How to mount DSH Go folders';

  @override
  String get fileSharingMountGuideBody =>
      'Your system doesn\'t expose a built-in DocumentsUI picker (common on some custom Android ROMs). Mount manually with a SAF file manager:\n\n1. Open MT Manager or Material Files\n2. Choose \"Add local storage\" / \"Storage Access Framework\" in the sidebar\n3. Select the DSH Go workspace or rootfs entry to grant access\n\nNote: this folder won\'t appear over USB (MTP). Turning the switch off immediately revokes access for saved bookmarks.';

  @override
  String get fileSharingMountGuideEnableFirst =>
      'Turn on Workspace sharing or Ubuntu rootfs maintenance mode first, then mount from your file manager.';

  @override
  String get fileSharingFailureAction => 'Rootfs maintenance';

  @override
  String get fileSharingEngineLocked => 'Rootfs maintenance mode (startup locked)';

  @override
  String get fileSharingUnavailable => 'Ubuntu directory sharing isn\'t supported in this version. Update the app.';

  @override
  String get fileSharingSaveFailed => 'Couldn\'t save directory sharing setting. Try again.';

  @override
  String get fileSharingErrorLocked => 'Rootfs maintenance mode is on. Turn it off before starting the engine.';

  @override
  String get fileSharingErrorFailed => 'Operation didn\'t finish. Check engine status and logs.';

  @override
  String get harmonyUnknownResults =>
      'Some tool calls were interrupted with unknown outcomes (they may have run). Review them before using tools again.';

  @override
  String get harmonyUnknownResultsReview => 'Review';

  @override
  String get harmonyUnknownResultsTitle => 'These tool calls have unknown results';

  @override
  String harmonyUnknownResultsBody(String tools) {
    return '$tools\n\nThe app was interrupted while waiting, so these calls may have already run—check first (e.g., if files changed).\n\nContinuing won\'t rerun them or mark them as succeeded.';
  }

  @override
  String get harmonyUnknownResultsContinue => 'Continue this conversation';

  @override
  String get harmonyUnknownResultsChanged => 'Something changed. Please look again.';

  @override
  String get harmonyUnknownResultsFailed => 'Couldn\'t confirm that. Try again.';

  @override
  String get harmonyCallsNotRecorded =>
      'Local engine can\'t track tool state, so tool calls are paused. Restart the engine and try again.';

  @override
  String get harmonyAccessSubtitle => 'What each feature needs from HarmonyOS';

  @override
  String get harmonyNotifyWhy => 'While the app is running, tells you when a reply ends or needs you';

  @override
  String get harmonyKwSystemAccess => 'permissions,grant,microphone,notification permission,reply alerts,voice input';

  @override
  String get harmonyBackgroundSubtitle => 'On-device chats pause soon after the app leaves the screen';

  @override
  String get harmonyBackgroundAway => 'When the app leaves the screen';

  @override
  String get harmonyBackgroundLocal =>
      'Active chats pause shortly after leaving the screen (timing is up to the system) and try to resume when you return';

  @override
  String get harmonyBackgroundRemoteTitle => 'Connected remote host';

  @override
  String get harmonyBackgroundRemote => 'Replies there keep running';

  @override
  String get harmonyBackgroundLong => 'Long tasks';

  @override
  String get harmonyBackgroundStay => 'Keep the app on screen';

  @override
  String get harmonyBackgroundUseRemote => 'Or run them on a connected remote host';

  @override
  String get harmonyEngineBackgroundHint => 'The on-device engine pauses soon after the app leaves the screen';

  @override
  String get harmonyKwBackground => 'background activity,keep alive,suspended,paused,killed';

  @override
  String get harmonyPausedInBackground => 'May have paused in the background';

  @override
  String get harmonyAlertsRequirement =>
      'Alerts only fire while the app is running; HarmonyOS quickly suspends it off-screen, pausing alerts';

  @override
  String get harmonyLiveUnavailable => 'This version has no progress notification';

  @override
  String get harmonySchedulesLocal =>
      'On-device schedules only fire while the app is running—they won\'t trigger while suspended';

  @override
  String get harmonyPageUnavailable => 'This page isn\'t available in this version';

  @override
  String get harmonyNotificationSettingsFailed =>
      'Couldn’t open system settings. Turn on notifications in Settings → Notifications & status bar → DSH Go.';

  @override
  String get harmonySearchUnavailable => 'This isn\'t available in this version';

  @override
  String get harmonyCredentialsSection => 'Keys';

  @override
  String get harmonyCredentialsUnreadable => 'Saved keys can’t be read';

  @override
  String get harmonyCredentialsUnreadableHint =>
      'Saved keys can’t be read. Clear them in Settings → Privacy and sharing, then try again.';

  @override
  String get harmonyCredentialsClear => 'Clear saved keys';

  @override
  String get harmonyCredentialsClearBody =>
      'Retrying won\'t fix this—you\'ll need to clear and start fresh.\n\nRemoves saved API keys, DSH Remote and forum sign-ins, and SSH passwords/keys (you\'ll need to re-enter them). Existing shared links stay up, but this phone can\'t delete them anymore. Chats and hosts stay. Can\'t be undone.';

  @override
  String get harmonyCredentialsClearAction => 'Clear keys';

  @override
  String get harmonyCredentialsCleared => 'Cleared. Enter them or sign in again.';

  @override
  String get harmonyCredentialsClearFailed => 'Couldn’t clear. Try again.';

  @override
  String get harmonyIconChangeFailed =>
      'Couldn’t change it. The launcher icon can’t change under a custom theme or in an app twin.';

  @override
  String get harmonyEngineUnclean => 'Didn\'t exit cleanly';

  @override
  String get harmonyFailureUnclean => 'The engine didn\'t exit cleanly';

  @override
  String get harmonyFailureUncleanHint =>
      'Cause unknown—the system may have closed the app, you may have swiped it away, or the engine crashed.';

  @override
  String get harmonyFailureHeld =>
      'Failed several times in a row, so auto-start is paused. Try starting manually or use another mode.';

  @override
  String get harmonyResetKept =>
      'Hosts, app settings, and saved keys stay safe. The app will reopen and finish the reset on startup.';

  @override
  String get harmonyResetReopening => 'Reset saved. The app is reopening';

  @override
  String get harmonyResetCommittedTitle => 'The app still needs to reopen';

  @override
  String get harmonyResetCommittedBody =>
      'Reset is queued and will finish on next launch. Reopen now, or close and open it yourself.';

  @override
  String get harmonyResetUnknownTitle => 'Not sure the reset was saved';

  @override
  String get harmonyResetUnknownBody =>
      'Reopen the app: if queued, the reset will finish; otherwise your chats and files are untouched.';

  @override
  String get harmonyResetNotCommittedTitle => 'Nothing was reset';

  @override
  String get harmonyResetNotCommittedBody =>
      'Your chats and files are still there. The engine has stopped and comes back when the app reopens.';

  @override
  String get harmonyResetInstalling => 'The runtime is installing. Try again once it\'s done';

  @override
  String get harmonyResetOlderPendingTitle => 'A reset is already waiting';

  @override
  String get harmonyResetOlderPendingBody => 'Reopen the app to finish it. These choices weren\'t applied.';

  @override
  String get harmonyReopenApp => 'Reopen';

  @override
  String get harmonyResetPendingTitle => 'The reset isn\'t finished';

  @override
  String get harmonyResetPendingBody => 'Reopen the app to go on. The local engine won\'t start until then.';

  @override
  String get harmonyResetFinishing => 'Finishing the reset';

  @override
  String get harmonyResetDone => 'The runtime has been reset';

  @override
  String get harmonyResetMaybeDone => 'App reopened. If your chats are still here, the reset didn\'t apply—try again.';

  @override
  String get harmonyUninstallHint => 'Deletes the unpacked runtime and local data';

  @override
  String get harmonyUninstallBody =>
      'Also deletes local chats, workspaces, plugins, settings, UI config, and skills, then reopens the app.\n\nThe bundled runtime stays inside the app package until you uninstall the app.';

  @override
  String get harmonyKwEngineUninstall => 'uninstall,remove runtime,clear local data';

  @override
  String get harmonyUpdateNoticeTitle => 'See the release page for how to get it';

  @override
  String get harmonyUpdateNoticeText =>
      'HarmonyOS can\'t update inside the app, and the release page may not have a HarmonyOS package yet.';

  @override
  String get harmonyUpdateNoticeNoPage => 'This version has no download page yet. Check again later.';

  @override
  String get harmonyLiveTitle => 'Progress notification';

  @override
  String get harmonyLiveSwitch => 'Show a progress notification';

  @override
  String get harmonyLiveSubtitle => 'Keeps one status notification while a conversation runs';

  @override
  String get harmonyLiveFooter => 'This is a plain notification. It stops updating once the system suspends the app.';

  @override
  String get harmonyLockScreenPrivacy =>
      'Lock screen content visibility is controlled by the system—check its lock screen notification settings';

  @override
  String get harmonyLiveBlockedTitle => 'The system isn\'t allowing progress notifications';

  @override
  String get harmonyLiveBlockedText => 'Turn on notifications for DSH Go in system settings';

  @override
  String get harmonyAlertsOffTitle => 'Alert notifications are off';

  @override
  String get harmonyAlertsOffText => 'You won\'t be alerted when a reply finishes or needs your approval';

  @override
  String get harmonyEnableBanner => 'Banners are off by default. To see them, turn on banner notifications';

  @override
  String get harmonyKwNotifyLive => 'progress notification,notification progress,status bar progress';

  @override
  String get harmonyTerminalNoPty => 'This engine has no interactive terminal. Connect to an SSH host for one';

  @override
  String get harmonyTerminalSupportedHosts => 'Available on SSH hosts';

  @override
  String get harmonyPluginRemoveRefused => 'This engine can\'t remove plugins';

  @override
  String get harmonyPluginRefusedHint =>
      'You can turn bundled plugins on or off, or connect a computer to manage plugins';

  @override
  String get harmonyVoiceLocalLine => 'On-device HarmonyOS has no voice model';

  @override
  String get harmonyPasswordStorageHelp => 'Saved only on this phone, encrypted by the system keystore';

  @override
  String get harmonyKeyStorageHelp =>
      'Saved only on this phone, encrypted by the system keystore. Supports Ed25519, RSA and ECDSA.';

  @override
  String get harmonyUsageNotSent => 'Usage statistics aren\'t sent on HarmonyOS for now';

  @override
  String get harmonyVoiceSystemHint => 'Uses the system\'s speech recognition';

  @override
  String get harmonyVoiceSystemHintChinese => 'Uses the system\'s speech recognition, Chinese only';

  @override
  String get harmonyVoiceAutoHint =>
      'Uses DeepSeek when you\'re signed in or have an API key, otherwise the system\'s speech recognition';

  @override
  String get harmonyVoiceSystemUnavailable => 'The system\'s speech recognition isn\'t available';

  @override
  String get harmonyNetworkRelayOnly => 'This version goes through the relay, end-to-end encrypted the whole way.';

  @override
  String get harmonyNetworkFallbackRelayOnly => 'This version only uses the relay';

  @override
  String get harmonySetupStay => 'Stay on this page while it installs';

  @override
  String get harmonyLaunchEmbedded => 'Inside the app';

  @override
  String get harmonyLaunchNodeExited => 'The engine exited';

  @override
  String get harmonyKwAccent => 'color,colour,accent,palette';

  @override
  String get harmonyKwPets => 'pet,pets,companion,whale';

  @override
  String get harmonyKwVoice => 'speech recognition,dictation,microphone,mic,voice';

  @override
  String get harmonyBackgroundSubtitleLong =>
      'A running conversation tries to keep going after the app leaves the screen';

  @override
  String get harmonyBackgroundLocalLong =>
      'Can request a background task so chats keep running (shown in the notification bar).\n\nIf denied or reclaimed by the system, the chat pauses and tries to resume when you return';

  @override
  String get harmonyEngineBackgroundHintLong => 'A running conversation tries to keep going after you leave the screen';

  @override
  String get harmonyAlertsRequirementLong =>
      'Alerts work while a chat runs in the background, and stop once the system suspends the app';

  @override
  String get harmonySaveToFile => 'Save to file';

  @override
  String get harmonySaveChooseLocation => 'Choose where to save';

  @override
  String get harmonySaving => 'Saving…';

  @override
  String get harmonySaved => 'Saved';

  @override
  String get harmonyCommandExportDescription => 'Export this chat’s full history as a ZIP to share or save to a file';

  @override
  String get harmonySafeEnterTitle => 'Start in Safe mode?';

  @override
  String get harmonySafeEnterBody =>
      'Starts with bundled defaults and skips your installed plugins. Your chats and original settings remain untouched.';

  @override
  String get harmonySafeReopenNote => 'Replies in progress stop, and the app reopens.';

  @override
  String get harmonyRestoredReopening => 'Restored the last good configuration. The app is reopening';

  @override
  String harmonySafeRepairPrompt(String what) {
    return 'My DSH has a problem in normal mode ($what). It\'s in Safe mode now, on the default configuration that comes with the app, and my own configuration is untouched. Find the cause, and tell me what you\'d change before changing it.';
  }

  @override
  String get harmonyRemindersTitle => 'Alarms and timers';

  @override
  String get harmonyRemindersCanHint =>
      'Handled by the system without waking the engine. If the system declines it, the AI will let you know';

  @override
  String get harmonyRemindersNoBuild => 'This version doesn\'t have system reminders';

  @override
  String get harmonyRemindersNoDevice => 'This device doesn\'t have system reminders';

  @override
  String get harmonyReminderSet => 'Reminder set';

  @override
  String get harmonyReminderRefused =>
      'System declined the reminder—nothing set (may be at its limit or unavailable here).';

  @override
  String get harmonyPluginVoiceUnavailable => 'This device can\'t listen for you';

  @override
  String get hostDetailsConnectionType => 'Connection type';

  @override
  String get hostDetailsSshNetworkHint =>
      'Uses an SSH tunnel. LAN / P2P route inspection and latency measurements are not available for this connection.';

  @override
  String get hubSessionDetails => 'Chat details';

  @override
  String get hubTerminal => 'Terminal';

  @override
  String get hubSessionNoTurns => 'No complete turns yet';

  @override
  String get hubSessionElapsed => 'Time';

  @override
  String get hubSessionSteps => 'Steps';

  @override
  String get hubSessionChangedFiles => 'Files changed';

  @override
  String get hubSessionTrajectoryHint => 'Steps and time for each turn appear here';

  @override
  String get hubSessionLoadEarlier => 'Load earlier turns';

  @override
  String get hubSessionShowInChat => 'Show in chat';

  @override
  String get hubSessionShowSteps => 'Show steps';

  @override
  String get hubSessionError => 'Error';

  @override
  String get hubSessionInterrupted => 'Interrupted';

  @override
  String get hubSessionOutputLimit => 'Output limit reached';

  @override
  String get hubSessionNoChanges => 'No files changed yet';

  @override
  String get hubSessionShellChangesHint => 'Files changed with shell commands aren’t shown here';

  @override
  String get hubSessionChanges => 'Chat changes';

  @override
  String get hubSessionChangesNote => 'Only changes made with write and edit tools in loaded history are included';

  @override
  String get hubSessionNoGoal => 'No goal or to-dos yet';

  @override
  String get hubSessionGoalHint => 'AI lists to-dos for complex tasks. Follow their progress here';

  @override
  String get hubSessionGoal => 'Goal';

  @override
  String get hubSessionPlanMode => 'Plan mode';

  @override
  String get hubSessionPlanSwitching => 'Switching plan mode';

  @override
  String get hubSessionPlanHint => 'AI plans first, without changing files';

  @override
  String get hubSessionTodos => 'To-dos';

  @override
  String get hubSessionNotStarted => 'Not started';

  @override
  String get hubSessionTokenSpeed => 'tokens/sec';

  @override
  String get hubSessionTurnUsage => 'Usage by turn';

  @override
  String get hubSessionNoSubagents => 'No subagents sent';

  @override
  String get hubSessionDelegations => 'Delegation history';

  @override
  String get hubTabTrajectory => 'Trajectory';

  @override
  String get hubTabChanges => 'Changes';

  @override
  String get hubTabFiles => 'Files';

  @override
  String get hubTabProgress => 'Progress';

  @override
  String get hubTabContext => 'Context';

  @override
  String get hubTabSubagents => 'Subagents';

  @override
  String get hubTabJobs => 'Jobs';

  @override
  String get hubSessionJobs => 'Jobs';

  @override
  String get hubPlugins => 'Plugins';

  @override
  String get hubSettingsFullAccessTitle => 'Turn on Full access?';

  @override
  String get hubSettingsFullAccessBody => 'AI won’t ask before running commands or changing files.';

  @override
  String get hubSettingsStorageTitle => 'Let AI access phone files?';

  @override
  String get hubSettingsStorageAllow => 'Allow access';

  @override
  String get hubSettingsStorageDenied =>
      'Storage access wasn’t granted. Allow “All files access” for DSH Go in system settings, then try again.';

  @override
  String get hubSettingsRestartRequired => 'Takes effect after restarting the engine';

  @override
  String get hubSettingsRestartNow => 'Restart now';

  @override
  String get hubSettingsInterface => 'Interface';

  @override
  String get hubSettingsChat => 'Chat';

  @override
  String get hubSettingsAutoCommands => 'Auto-run commands';

  @override
  String get hubSettingsPhoneFiles => 'Access phone files';

  @override
  String get hubSettingsPhoneFilesHint => 'AI can read and write phone storage';

  @override
  String get hubSettingsVisualReplies => 'Visual replies';

  @override
  String get hubSettingsVisualRepliesHint => 'Charts, comparisons and tappable options';

  @override
  String get hubSettingsPhoneControl => 'Phone control';

  @override
  String get hubSettingsPhoneControlHint => 'See your screen and tap for you';

  @override
  String get hubSettingsPreferences => 'Personal preferences';

  @override
  String get hubSettingsAppearance => 'Appearance';

  @override
  String get hubSettingsChatTextSize => 'Chat text size';

  @override
  String get hubSettingsCollapseSteps => 'Collapse steps when done';

  @override
  String get hubSettingsCollapseStepsHint => 'Fold thinking and tool calls into one line';

  @override
  String get hubSettingsWebPhoneLayout => 'Web phone layout';

  @override
  String get hubSettingsWebPhoneLayoutHint => 'Adapt DSH Web to phone screens';

  @override
  String get hubSettingsEngineExtensions => 'Engine and extensions';

  @override
  String get hubSettingsEngine => 'Local engine';

  @override
  String get hubSettingsProviders => 'Models';

  @override
  String get hubSettingsEngineSettings => 'Engine parameters';

  @override
  String get hubSettingsShareConfig => 'Share configuration';

  @override
  String get hubSettingsAllFeatures => 'All features';

  @override
  String get hubSettingsAbout => 'About';

  @override
  String get hubSettingsCommunity => 'Community';

  @override
  String get hubSettingsLicenses => 'Open-source licenses';

  @override
  String get hubSettingsAccount => 'DeepSeek account';

  @override
  String get hubSettingsSigningIn => 'Signing in…';

  @override
  String get hubSettingsInvalidKey => 'Invalid API key. Can’t check balance';

  @override
  String get hubSettingsNoApiKey => 'No API key set';

  @override
  String get hubSettingsApiKeyHint => 'Add an API key to start chatting';

  @override
  String get hubSettingsSignInAccount => 'Sign in to DeepSeek';

  @override
  String get hubSettingsOrApiKey => 'Or add an API key';

  @override
  String get hubPluginShare => 'Share plugin';

  @override
  String get hubPluginDetails => 'Plugin details';

  @override
  String get hubPluginFeatured => 'Editor’s pick';

  @override
  String get hubPluginWebOnly => 'Web only';

  @override
  String get hubPluginStars => 'Stars';

  @override
  String get hubPluginSource => 'Source';

  @override
  String get hubPluginInstalledVersion => 'Installed version';

  @override
  String get hubPluginRequiresDsh => 'Requires DSH';

  @override
  String get hubPluginPackageName => 'Package name';

  @override
  String get hubPluginHomepage => 'Homepage';

  @override
  String get hubPluginRepository => 'Repository';

  @override
  String get hubPluginManageTitle => 'Manage plugin';

  @override
  String get hubPluginManage => 'Manage';

  @override
  String get hubPluginSafeModeInstall => 'Can’t install in Safe mode';

  @override
  String get hubPluginInstallCommand => 'Get install command';

  @override
  String get hubPluginInstallComputer => 'Install on computer';

  @override
  String get hubPluginInstalling => 'Installing…';

  @override
  String get hubPluginAllowBuilds => 'Allow scripts and retry';

  @override
  String get hubPluginRetryInstall => 'Retry install';

  @override
  String get hubPluginOfficial => 'Official DSH';

  @override
  String get hubPluginNotLoaded => 'Couldn’t load';

  @override
  String get hubPluginComponents => 'Components';

  @override
  String get hubPluginSafeModeRemove => 'Can’t uninstall in Safe mode';

  @override
  String get hubPluginRemoveCommand => 'Get uninstall command';

  @override
  String get hubPluginRemoveComputer => 'Uninstall on computer';

  @override
  String get hubPluginUninstall => 'Uninstall';

  @override
  String hubSessionTurns(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count turns', one: '1 turn');
    return '$_temp0';
  }

  @override
  String hubSessionTurnsRunning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count turns · In progress',
      one: '1 turn · In progress',
    );
    return '$_temp0';
  }

  @override
  String hubSessionStepCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count steps', one: '1 step');
    return '$_temp0';
  }

  @override
  String hubSessionWaitTime(String duration) {
    return 'Waited $duration for you';
  }

  @override
  String hubSessionTurn(int turn) {
    return 'Turn $turn';
  }

  @override
  String hubSessionFileCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Changed $count files',
      one: 'Changed 1 file',
    );
    return '$_temp0';
  }

  @override
  String hubSessionEditCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Edited $count times', one: 'Edited once');
    return '$_temp0';
  }

  @override
  String hubSessionTurnOf(int turn, int total) {
    return 'Turn $turn / $total';
  }

  @override
  String hubSessionCacheHit(String percent) {
    return '$percent cached';
  }

  @override
  String get hubSessionBlocked => 'Blocked';

  @override
  String hubSessionBlockedReason(String reason) {
    return 'Blocked: $reason';
  }

  @override
  String hubSessionTodoSemantics(String content, String status) {
    return '$content, $status';
  }

  @override
  String get hubSettingsStorageBody =>
      'AI can read and change your photos, downloads and documents. The engine restarts once.';

  @override
  String hubSettingsBalance(String amount) {
    return 'Balance $amount';
  }

  @override
  String hubSettingsBalanceLow(String amount) {
    return 'Balance $amount · Low balance';
  }

  @override
  String hubSettingsAccountSemantics(String title, String subtitle) {
    return 'Account: $title, $subtitle';
  }

  @override
  String hubSettingsHostSemantics(String name, String status) {
    return 'Remote host: $name, $status';
  }

  @override
  String get hubSettingsApiKey => 'DeepSeek API key';

  @override
  String hubPluginBrowserFailed(String address) {
    return 'Couldn’t open the browser. Visit $address manually';
  }

  @override
  String hubPluginYearMonth(int year, String month) {
    String _temp0 = intl.Intl.selectLogic(month, {
      '1': 'Jan',
      '2': 'Feb',
      '3': 'Mar',
      '4': 'Apr',
      '5': 'May',
      '6': 'Jun',
      '7': 'Jul',
      '8': 'Aug',
      '9': 'Sep',
      '10': 'Oct',
      '11': 'Nov',
      '12': 'Dec',
      'other': '$month',
    });
    return '$_temp0 $year';
  }

  @override
  String hubPluginUpdateTo(String version) {
    return 'Update to $version';
  }

  @override
  String hubPluginInstallOn(String host) {
    return 'Install on $host';
  }

  @override
  String hubPluginComponentCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count components', one: '1 component');
    return '$_temp0';
  }

  @override
  String get hubPluginComponentSeparator => ', ';

  @override
  String get hubGroupAi => 'AI';

  @override
  String get hubGroupCapabilities => 'Capabilities';

  @override
  String get hubGroupGeneral => 'General';

  @override
  String get hubGroupHosts => 'Hosts';

  @override
  String get hubGroupHelp => 'Help and about';

  @override
  String get hubPersonalization => 'Personalization';

  @override
  String get hubPersonalizationAboutYou => 'About you';

  @override
  String get hubPersonalizationReplies => 'Replies';

  @override
  String get hubPersonalizationWorkStyle => 'Working style';

  @override
  String get hubPrivacy => 'Privacy and sharing';

  @override
  String get hubPrivacySharing => 'Sharing';

  @override
  String get hubInterfaceHome => 'Home';

  @override
  String get hubInterfaceWebHint => 'DSH\'s own web app';

  @override
  String get hubInterfaceOpenWeb => 'Open the web app';

  @override
  String get hubInterfacePhoneLayout => 'Phone layout';

  @override
  String get hubTableTint => 'Table tint';

  @override
  String get hubTableTintFollow => 'Theme';

  @override
  String get hubTableTintFill => 'Tinted';

  @override
  String get hubTableTintNone => 'Plain';

  @override
  String get hubTableTintFillHint => 'Alternating rows, easier to scan long tables';

  @override
  String get hubTableTintFollowHint => 'Header tint only, body follows the reply';

  @override
  String get hubTableTintNoneHint => 'Grid lines only, the lightest';

  @override
  String get hubAbout => 'About DSH Go';

  @override
  String get hubAboutAuthor => 'Original author of DSH Go';

  @override
  String get hubAboutWebsite => 'Personal website';

  @override
  String get hubAboutBilibili => 'Bilibili profile';

  @override
  String get hubAboutX => 'X profile';

  @override
  String get hubAboutGithub => 'GitHub profile';

  @override
  String get hubAboutNewVersion => 'Update available';

  @override
  String get hubValueSet => 'Set';

  @override
  String get hubValueOff => 'Off';

  @override
  String get hubValueOneStep => 'One step left';

  @override
  String get hubValueAllowed => 'Allowed';

  @override
  String get hubValueNeedsSetup => 'Set up';

  @override
  String hubValueHosts(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count hosts', one: '1 host');
    return '$_temp0';
  }

  @override
  String get hubValueNoHosts => 'None';

  @override
  String hubValuePlugins(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count plugins', one: '1 plugin');
    return '$_temp0';
  }

  @override
  String get hubEngineStartup => 'Startup';

  @override
  String get hubThemeLightDark => 'Light and dark';

  @override
  String get hubPermissionPhone => 'Phone';

  @override
  String get hubPermissionPhoneConfirm => 'Phone control confirmation';

  @override
  String get hubHardwareEnterSends => 'Send with hardware Enter';

  @override
  String get hubHardwareEnterSendsHint =>
      'When on, Shift+Enter inserts a new line. The on-screen keyboard keeps newlines; Ctrl/⌘+Enter always sends.';

  @override
  String get hubQuickPanel => 'Swipe-left shortcuts';

  @override
  String get hubQuickPanelSwipe => 'Open with a left swipe';

  @override
  String get hubQuickPanelSwipeHint =>
      'Swipe right to left over the chat. Code blocks, tables and other content that scrolls sideways aren’t affected.';

  @override
  String get hubQuickPanelItems => 'What it lists';

  @override
  String get hubQuickPanelItemsNone => 'Nothing chosen: a left swipe won\'t open it';

  @override
  String easterEggKnockHint(int remaining) {
    String _temp0 = intl.Intl.pluralLogic(
      remaining,
      locale: localeName,
      other: '$remaining knocks left',
      one: '1 knock left',
    );
    return '$_temp0';
  }

  @override
  String easterEggKeepsakePill(int unlocked, int total) {
    return '$unlocked/$total keepsakes';
  }

  @override
  String get easterEggTicketEyebrow => 'DEEP-SEA SONAR · HIDDEN CHANNEL';

  @override
  String get easterEggTicketTitle => 'You found the door under the chimney';

  @override
  String get easterEggTicketBody =>
      'Thanks for tapping all the way down here. DSH Go is a little flying fish swimming inside your phone—may it help turn your wildest ideas into reality.';

  @override
  String get easterEggTicketFirstEcho => 'First echo';

  @override
  String get easterEggTicketHull => 'Hull';

  @override
  String get easterEggTicketBadges => 'Keepsakes';

  @override
  String get easterEggOpenCabinet => 'Open keepsake box';

  @override
  String get easterEggKeepTicket => 'Keep pass';

  @override
  String get easterEggCabinetTitle => 'Deep-sea keepsakes';

  @override
  String get easterEggCabinetSubtitle => 'Quiet marks along the voyage, ready for future flying-fish cards';

  @override
  String get easterEggViewTicket => 'View boarding pass';

  @override
  String get easterEggBadgeUnlit => 'Unlit';

  @override
  String get easterEggBadgeKnockerTitle => 'Chimney Knocker';

  @override
  String get easterEggBadgeKnockerDesc => 'Ten knocks on the author\'s name woke an echo down the chimney';

  @override
  String get easterEggBadgeNightTitle => 'Night Watch';

  @override
  String get easterEggBadgeNightDesc => 'Tuned in to the deep sea during the quiet hours after midnight';

  @override
  String get easterEggBadgeNightHint => 'Clue: Visit here between midnight and 5:00 AM';

  @override
  String get easterEggBadgeCabinTitle => 'Cabin Confidant';

  @override
  String get easterEggBadgeCabinDesc => 'Someone lives in the Companion Cabin to share the secret';

  @override
  String get easterEggBadgeCabinHint => 'Clue: Invite someone into the Companion Cabin and hear what she says';

  @override
  String get easterEggBadgeVoyagerTitle => 'Horizon Voyager';

  @override
  String get easterEggBadgeVoyagerDesc => 'Visited the chimneys.ai shore or linked a distant host';

  @override
  String get easterEggBadgeVoyagerHint => 'Clue: Visit chimneys.ai above, or add a remote host';

  @override
  String get easterEggBadgeWorkshopTitle => 'Workshop Creator';

  @override
  String get easterEggBadgeWorkshopDesc => 'Your creation is live in the Workshop for other captains to enjoy';

  @override
  String get easterEggBadgeWorkshopHint => 'Clue: Publish an approved creation in the Workshop';

  @override
  String get stargazerBadgeTitle => 'Stargazer';

  @override
  String stargazerBadgeDesc(String login) {
    return 'Lit a star for DSH Go on GitHub · Engraved for @$login';
  }

  @override
  String get stargazerBadgeHint =>
      'Clue: Star DSH Go on GitHub and verify on the About page to forge this gilded medal';

  @override
  String get stargazerInviteEyebrow => 'STARGAZER · KEEPSAKE MEDAL';

  @override
  String get stargazerInviteTitle => 'Stargazer Pixel Tag';

  @override
  String get stargazerInviteBody => 'Star on GitHub to inlay the gold star & stamp the back';

  @override
  String get stargazerInviteAction => 'Inspect';

  @override
  String get stargazerPlaqueEyebrow => 'STARGAZER TAG';

  @override
  String get stargazerPlaqueTitle => 'Tap to inspect in 3D';

  @override
  String get stargazerTiltHint => 'Drag 360° to inspect · Flip to view back stamp';

  @override
  String get stargazerSheetTitle => 'Inspect Tag';

  @override
  String get stargazerInspectFront => 'Front';

  @override
  String get stargazerInspectBack => 'Back';

  @override
  String get stargazerInspectZoom => 'Macro';

  @override
  String get stargazerSheetLead =>
      'Every GitHub Star is a beacon guiding this little flying fish farther out to sea. Verify with read-only zero-scope GitHub access to engrave your handle forever.';

  @override
  String get stargazerSignInTitle => 'Connect GitHub to verify Star';

  @override
  String get stargazerSignInLead => 'Reads only your public profile and public star status (no repo or write scopes).';

  @override
  String stargazerVerifySignedIn(String login) {
    return 'Verify @$login & forge medal';
  }

  @override
  String get stargazerConnectAndVerify => 'Connect GitHub & verify';

  @override
  String get stargazerOpenRepo => 'Star DSH Go on GitHub';

  @override
  String stargazerChecking(String login) {
    return 'Checking GitHub star status for @$login…';
  }

  @override
  String stargazerNotYetStarred(String login) {
    return 'Connected as @$login, but no star found on the repo yet. Star the repo below, then tap Verify again to forge your medal!';
  }

  @override
  String get stargazerVerifyAgain => 'Starred it — verify again';

  @override
  String get stargazerNetworkError => 'Couldn\'t reach GitHub right now. Please try again in a moment.';

  @override
  String get stargazerUnconfigured => 'GitHub sign-in isn\'t configured in this build.';

  @override
  String get stargazerForgedTitle => 'Your Gilded Star Medal is forged';

  @override
  String get stargazerForgedBody =>
      'Displayed permanently on About and in your Keepsake Box—and someone in the Companion Cabin has a thank-you waiting for you.';

  @override
  String get stargazerEngravedAccount => 'Engraved for';

  @override
  String get stargazerEngravedDate => 'Starred on';

  @override
  String get stargazerSwitchAccount => 'Switch GitHub account';

  @override
  String get whaleIslandTitle => 'Whale Island · 3D Cabin';

  @override
  String whaleIslandNumberedTitle(int serialNo) {
    return 'Whale Island #$serialNo';
  }

  @override
  String get whaleIslandCardLitPendingSubtitle => 'The warm lamp is lit · Sync your global island number';

  @override
  String get whaleIslandOneTapStarCta => 'Star on GitHub & claim your island';

  @override
  String whaleIslandVerifyNowSignedIn(String login) {
    return 'Already starred? Verify @$login';
  }

  @override
  String get whaleIslandVerifyNowConnect => 'Already starred? Connect GitHub to claim';

  @override
  String get whaleIslandReturnGuideSignedIn =>
      'Return here after starring—we\'ll verify and engrave your number automatically';

  @override
  String get whaleIslandReturnGuideSignIn =>
      'Once you\'ve starred, connect GitHub in one step to claim your unique number';

  @override
  String whaleIslandDaysTogether(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days together',
      one: '1 day together',
    );
    return '$_temp0';
  }

  @override
  String get whaleIslandMoodNight => 'Night';

  @override
  String get whaleIslandMoodSunset => 'Sunset';

  @override
  String get whaleIslandMoodMorning => 'Morning';

  @override
  String get whaleIslandCamOverview => 'Overview';

  @override
  String get whaleIslandCamWhale => 'Whale';

  @override
  String get whaleIslandCamPlaque => 'Plaque';

  @override
  String get whaleIslandSyncNumber => 'Sync island number';

  @override
  String get whaleIslandSyncingNumber => 'Claiming your global island number…';

  @override
  String get whaleIslandClaimSyncError =>
      'Your Star is verified! Couldn\'t reach the island registry right now—tap Sync island number anytime to claim your sequential number.';

  @override
  String get whaleIslandClaimUnauthorized =>
      'Your GitHub sign-in expired. Reconnect GitHub to sync your island number.';

  @override
  String get whaleIslandStageLoading => 'Lighting the 3D cabin lamp…';

  @override
  String get whaleIslandStageUnavailable => 'Couldn\'t load the 3D Whale Island scene right now. Please try again.';

  @override
  String get whaleIslandZeroScopeNote => 'Zero write scope · Checks public star status only';

  @override
  String whaleIslandUnlockCelebration(int serialNo) {
    return 'Welcome home, keeper of Whale Island #$serialNo';
  }

  @override
  String whaleIslandStatsScarcity(int claimed, String nextSerial) {
    return '$claimed stargazers settled · Next NO. $nextSerial';
  }

  @override
  String get whaleIslandSettingsEntryTitle => 'Whale Island · 3D Diorama';

  @override
  String get whaleIslandSettingsEntryUnlit => 'Star to claim your own number';

  @override
  String get whaleIslandEntryValueUnlit => 'Star to claim';

  @override
  String whaleIslandSettingsEntryLit(int serial) {
    return 'Island #$serial · Enter 360° diorama';
  }

  @override
  String get whaleIslandStarPromptCardTitle => 'Star to claim your unique numbered 3D diorama';

  @override
  String get whaleIslandStarPromptCardSub => '829,440 unique rooms · Embossed serial nameplate';

  @override
  String get whaleIslandStarPromptPreviewBtn => 'Preview 3D';

  @override
  String get whaleIslandPosterBtn => 'Card';

  @override
  String get whaleIslandPosterTitle => 'Whale Island card';

  @override
  String get whaleIslandPosterSave => 'Save to Photos';

  @override
  String get whaleIslandPosterShare => 'Share card';

  @override
  String get whaleIslandPosterSaved => 'Saved to Photos';

  @override
  String get whaleIslandPosterSaveFailed => 'Couldn\'t save—try system share instead';

  @override
  String get whaleIslandPosterUnlitHint => 'Star DSH Go to get your number';

  @override
  String get whaleIslandCardUnnumbered => 'Whale Island · unnumbered';

  @override
  String get whaleIslandCardPalette => 'Card colours';

  @override
  String get whaleIslandCardVerseCreamStudio => 'Afternoon light on the canvas.\nNothing is in a hurry.';

  @override
  String get whaleIslandCardVerseMidnightGalaxy => 'Deep in the night,\nthe stars and the lamp are still awake.';

  @override
  String get whaleIslandCardVerseForestLetter =>
      'Halfway through a letter,\nthe trees outside turned a little greener.';

  @override
  String get whaleIslandCardVerseSunsetAmber => 'As the sun went down,\nthe little house lit up.';

  @override
  String get whaleIslandCardVerseDeepseaCabin => 'Outside, the deep sea.\nInside, a warm lamp.';

  @override
  String get whaleIslandCardVerseSakuraLoft => 'The tea half cold,\nthe blossoms still falling.';

  @override
  String get iosSaveToFiles => 'Save to Files';

  @override
  String get iosFilesFolderHint => 'DSH Go folder in the Files app';

  @override
  String get iosSavingToFiles => 'Saving to Files…';

  @override
  String get iosCommandExportDescription => 'Export this chat’s full history as a ZIP to share or save to Files';

  @override
  String get iosEnableBanners => 'Turn on Banners in Settings if they don’t appear';

  @override
  String get iosNotificationSettingsFailed =>
      'Couldn’t open system settings. Turn on notifications in Settings → DSH Go → Notifications.';

  @override
  String get iosRemoteAlertsRequirement =>
      'Remote host alerts need the app open — iOS suspends remote connections shortly after leaving; local tasks keep running with background protection';

  @override
  String get iosVoiceSystemHint => 'Use the system’s speech recognition';

  @override
  String get iosVoiceAllowSystem => 'Allow speech recognition in Settings';

  @override
  String get iosPluginsPermissionLocalThirdParty =>
      'Runs with DSH\'s permissions: can read/write files, run commands, and read API keys outside the sandbox.\n\nThird-party; not reviewed by DSH.';

  @override
  String get iosPluginsPermissionLocalTrusted =>
      'Runs with DSH\'s permissions: can read/write files, run commands, and read API keys outside the sandbox.\n\nOnly install plugins you trust.';

  @override
  String get iosIconChanged => 'Icon changed';

  @override
  String get iosPhotosDenied => 'Couldn’t save. Photos access is off.';

  @override
  String get iosRelocationOriginUnavailable =>
      'Found older chats, but their original location is missing. Your data is safe, though they can\'t resume yet.';

  @override
  String get iosRelocationSessionIsolated =>
      'Some chats couldn\'t migrate and were set aside with their files and error info. Export them in Diagnostics to report.';

  @override
  String get iosAccessSubtitle => 'What each feature needs from iOS';

  @override
  String get iosLinuxTitle => 'Linux environment';

  @override
  String get iosLinuxIntro =>
      'After install and a local engine restart, regular commands run in Linux (add Python etc. with apk).\n\nSystem changes still need approval; app access stays limited to workspaces and temp files.';

  @override
  String get iosLinuxInstall => 'Install the Linux environment';

  @override
  String get iosLinuxDownloadSize => 'About 4 MB';

  @override
  String get iosLinuxDownloading => 'Downloading';

  @override
  String get iosLinuxVerifying => 'Checking';

  @override
  String get iosLinuxExtracting => 'Unpacking';

  @override
  String get iosLinuxFinishing => 'Finishing';

  @override
  String get iosLinuxSystem => 'System';

  @override
  String get iosLinuxStorage => 'Storage used';

  @override
  String get iosLinuxUninstall => 'Uninstall the Linux environment';

  @override
  String get iosLinuxUninstallBody =>
      'Deletes the Linux environment and everything installed in it. Workspace files stay safe.';

  @override
  String get iosLinuxUninstallConfirm => 'Uninstall';

  @override
  String get iosLinuxUninstalling => 'Uninstalling…';

  @override
  String get iosLinuxRestartEngine => 'Installed. Restart the engine on this phone for commands to use it.';

  @override
  String get iosLinuxErrorNetwork => 'The download didn\'t work. Check the connection and try again.';

  @override
  String get iosLinuxErrorDamaged => 'The download was incomplete and has been discarded. Try again.';

  @override
  String get iosLinuxErrorNoSpace => 'There isn\'t enough storage on this phone.';

  @override
  String get iosLinuxErrorInUse => 'The Linux environment is in use. Reopen the app to uninstall it.';

  @override
  String get iosLinuxErrorOther => 'That didn\'t finish. Try again.';

  @override
  String get iosLinuxState => 'Status';

  @override
  String get iosLinuxStatePaused => 'Paused';

  @override
  String get iosLinuxSuspendedBody =>
      'A Linux command was still running when the app last closed and may have caused a crash.\n\nLinux is paused to prevent repeat crashes (everything else works normally). Re-enable anytime.';

  @override
  String get iosLinuxResume => 'Turn Linux back on';

  @override
  String get iosLinuxResumed => 'Turned back on. Restart the local engine for commands to use it.';

  @override
  String get iosLinuxErrorBusy => 'Linux is still in use. Try again once the command stops, or reopen the app.';

  @override
  String get iosPhoneLinkTitle => 'On-device connection';

  @override
  String get iosPhoneLinkIntro =>
      'Reads the screen, taps, and types via this iPhone\'s developer services—no computer needed. Turn on Developer Mode and connect LocalDevVPN first.\n\nApprove each task once for up to 30 minutes; pause anytime.';

  @override
  String get iosPhoneLinkUnavailable => 'Needs iOS 17 or later.';

  @override
  String get iosPhoneLinkStepPairing => 'Import a pairing record';

  @override
  String get iosPhoneLinkPairingHint => 'A remote pairing file (.plist) made on a Mac or Windows computer';

  @override
  String get iosPhoneLinkPairingDevice => 'Kept on this phone';

  @override
  String get iosPhoneLinkPairingSession => 'This time only, cleared when the app quits';

  @override
  String get iosPhoneLinkPairingLocked => 'The saved record can be read once the phone is unlocked';

  @override
  String get iosPhoneLinkPairingUnreadable => 'The saved record can\'t be read. Import it again.';

  @override
  String get iosPhoneLinkImport => 'Import';

  @override
  String get iosPhoneLinkReplace => 'Replace';

  @override
  String get iosPhoneLinkLegacy => 'A pairing file from an earlier version was found';

  @override
  String get iosPhoneLinkLegacyHint =>
      'Moving it saves it the way you choose, then deletes the old file. It isn\'t used until then.';

  @override
  String get iosPhoneLinkMigrate => 'Move';

  @override
  String get iosPhoneLinkStepEnable => 'Turn on the developer connection';

  @override
  String get iosPhoneLinkEnableHint => 'Off by default. Turning it off stops any phone task at once.';

  @override
  String get iosPhoneLinkStepCheck => 'Check the connection';

  @override
  String get iosPhoneLinkCheckHint => 'Confirms the VPN, pairing and developer services all work';

  @override
  String get iosPhoneLinkCheck => 'Check';

  @override
  String get iosPhoneLinkChecked => 'The connection works';

  @override
  String get iosPhoneLinkReadOnly =>
      'Connected for screen reading and opening apps; tapping, scrolling and typing need XCTest enhancement';

  @override
  String get iosPhoneLinkErrorServices =>
      'Developer services don\'t support this CoreDevice connection (redownloading may not help if mounted).\n\nUse XCTest enhancement or take over manually.';

  @override
  String get iosPhoneLinkDdi => 'Developer disk image';

  @override
  String get iosPhoneLinkDdiHint =>
      'Needed for some features (~17 MB). Downloaded from the third-party DeveloperDiskImage mirror (not Apple), verified by fixed hash, then personalized for this iPhone by Apple.';

  @override
  String get iosPhoneLinkDdiPrepare => 'Prepare';

  @override
  String get iosPhoneLinkDdiMount => 'Mount';

  @override
  String get iosPhoneLinkDdiMounted => 'Mounted';

  @override
  String get iosPhoneLinkDdiMountedHint => 'Developer disk image is mounted on this iPhone.';

  @override
  String get iosPhoneLinkDdiCachedHint =>
      'Image cached on this phone. Connect LocalDevVPN and tap Mount to personalize and mount.';

  @override
  String get iosPhoneLinkDdiDownloadOnly => 'Download image cache first';

  @override
  String get iosPhoneLinkDdiDownloadOnlyHint =>
      'Doesn\'t need LocalDevVPN. Download while GitHub is reachable, then switch to LocalDevVPN to mount.';

  @override
  String get iosPhoneLinkDdiDownload => 'Download';

  @override
  String get iosPhoneLinkWorking => 'Working…';

  @override
  String iosPhoneLinkDownloading(String done, String total) {
    return 'Downloading $done of $total';
  }

  @override
  String get iosPhoneLinkClear => 'Clear the pairing record';

  @override
  String get iosPhoneLinkClearHint =>
      'Also turns the developer connection off. Copies on your computer or in Files are yours to delete.';

  @override
  String get iosPhoneLinkClearConfirm => 'Clear the pairing record?';

  @override
  String get iosPhoneLinkEnhanceTitle => 'Optional';

  @override
  String get iosPhoneLinkXctest => 'XCTest enhancement';

  @override
  String get iosPhoneLinkXctestHint =>
      'Needs PhoneRunner installed and signed separately to read UI elements; uses on-device connection when off.\n\nSome apps may require re-login or refuse.';

  @override
  String get iosPhoneLinkClipboardTitle => 'Restore your clipboard';

  @override
  String get iosPhoneLinkClipboardHint =>
      'Typing temporarily used the clipboard. Confirm the other app finished or cancelled pasting before restoring.';

  @override
  String get iosPhoneLinkClipboardRestore => 'Restore';

  @override
  String get iosPhoneLinkClipboardOverwrite => 'Restore anyway, replacing what is there now';

  @override
  String get iosPhoneLinkClipboardDiscard => 'Discard the saved clipboard';

  @override
  String get iosPhoneLinkErrorBusy =>
      'Another setup step is still running. Return to “On-device connection”, tap Cancel, confirm LocalDevVPN is connected, and check again.';

  @override
  String get iosPhoneLinkErrorForeground => 'Do this with the app open and the phone unlocked.';

  @override
  String get iosPhoneLinkErrorPairingInvalid => 'This file isn\'t a usable remote pairing record.';

  @override
  String get iosPhoneLinkErrorStorage => 'Save failed: “Kept on this phone” requires a device passcode.';

  @override
  String get iosPhoneLinkErrorPairingRequired => 'Import a pairing record first.';

  @override
  String get iosPhoneLinkErrorTunnel =>
      'Can\'t reach on-device services. Confirm LocalDevVPN is connected and Developer Mode is on, then check again.';

  @override
  String get iosSpeechCallEndNoRecognizer =>
      'No speech recognizer available: sign in to DeepSeek, add an API key, or set up another cloud recognizer.\n\nLocal voice model downloads aren\'t available on iOS yet.';

  @override
  String get iosSpeechCallEndNoRecognizerSignedIn =>
      'This connection can\'t use your signed-in account for call audio (e.g., via DSH Remote).\n\nAdd a DeepSeek API key or another cloud recognizer (local voice models aren\'t available on iOS yet).';

  @override
  String get iosPhoneLinkErrorPairingRejected =>
      'The phone didn\'t accept this pairing record. Make a new one and import it.';

  @override
  String get iosPhoneLinkErrorDdiNeeded => 'The developer disk image needs preparing first.';

  @override
  String get iosPhoneLinkErrorDdiDownload => 'The download didn\'t work. Check the network and try again.';

  @override
  String get iosPhoneLinkErrorDdiIntegrity => 'The downloaded image failed its check and was thrown away.';

  @override
  String get iosPhoneLinkErrorDdiUnsupported => 'There\'s no image for this phone\'s model or iOS version.';

  @override
  String get iosPhoneLinkErrorDdiMount => 'Mounting didn\'t work. An image already in use isn\'t replaced.';

  @override
  String get iosPhoneLinkErrorClipboardChanged => 'Something else was copied since, so it wasn\'t restored.';

  @override
  String get iosPhoneLinkFaulted => 'The last connection didn\'t confirm it closed';

  @override
  String get iosPhoneLinkFaultedHint =>
      'New connections are paused so two sessions never control the phone at once.\n\nThis clears once the previous session closes; if it stays stuck, force-quit and reopen the app.';

  @override
  String iosPhoneLinkErrorOther(String code) {
    return 'Didn\'t finish ($code).';
  }

  @override
  String get iosPetPipTitle => 'Pet picture-in-picture';

  @override
  String get iosPetPipHint =>
      'Optional pet window to help keep the app alive in the background. Phone control uses system continued tasks and doesn\'t require PiP or a pet.';

  @override
  String get iosPetPipRequired => 'Optional, off by default';

  @override
  String get iosPetPipReady => 'Ready; it appears when a phone task starts';

  @override
  String get iosPetPipKeepingAlive => 'Keeping the app running in the background';

  @override
  String get iosPetPipAlways => 'Keep it after tasks end';

  @override
  String get iosPetPipStart => 'Start picture-in-picture';

  @override
  String get iosPetPipStartHint => 'If picture-in-picture didn\'t appear on its own, open it here';

  @override
  String get iosPetPipPaused => 'The phone task was paused from picture-in-picture';

  @override
  String get iosPetPipReview => 'Resume or stop';

  @override
  String get iosPetPipResume => 'Resume';

  @override
  String get iosPetPipChoosePet => 'Choose';

  @override
  String get iosPetPipErrorNoPet => 'Choose a pet first';

  @override
  String get iosPetPipErrorUnsupported => 'This phone doesn\'t support picture-in-picture';

  @override
  String get iosPetPipErrorLocked => 'Picture-in-picture stopped when the phone locked';

  @override
  String get iosPetPipErrorAudio => 'Picture-in-picture stopped while recording, a call or other audio took over';

  @override
  String get iosPetPipErrorPack => 'This pet\'s artwork has a problem. Try another one.';

  @override
  String get iosPetPipErrorStart => 'Picture-in-picture couldn\'t open';

  @override
  String get iosPetPipErrorClosed => 'Picture-in-picture was closed';

  @override
  String iosPetPipErrorOther(String code) {
    return 'Picture-in-picture stopped ($code)';
  }

  @override
  String get iosPetPipChoosePetHint => 'Pick one in pet settings';

  @override
  String get iosPetPipReopen => 'Get picture-in-picture ready again';

  @override
  String get launchScreenTitle => 'Launch screen';

  @override
  String get launchDefault => 'Default';

  @override
  String get launchCustom => 'Custom';

  @override
  String get launchFit => 'Fit';

  @override
  String get launchFitFill => 'Fill';

  @override
  String get launchFitCenter => 'Center';

  @override
  String get launchFrame => 'Reposition';

  @override
  String get launchBackground => 'Background';

  @override
  String get launchBackdropAuto => 'Auto';

  @override
  String get launchBackdropEdge => 'From picture';

  @override
  String get launchBackdropWhite => 'White';

  @override
  String get launchBackdropBlack => 'Black';

  @override
  String get launchSound => 'Play sound';

  @override
  String get launchSoundHint => 'The video\'s own sound; quiet when your phone is on silent or vibrate';

  @override
  String get launchReplace => 'Replace picture or video';

  @override
  String get launchPreview => 'Preview';

  @override
  String get launchFooter =>
      'Pictures and animations up to 8 MB, videos up to 30 MB. Plays through once on a cold start; tap to skip.';

  @override
  String get launchChanged => 'Launch screen changed';

  @override
  String launchChangedSize(String size) {
    return 'Launch screen changed · $size';
  }

  @override
  String get launchTooLarge => 'The picture is over 8 MB';

  @override
  String get launchOverLimit => 'The file is over 30 MB';

  @override
  String get launchUnsupported => 'Use a PNG, JPEG, WebP, GIF or MP4';

  @override
  String get launchUnreadable => 'Couldn’t read this file';

  @override
  String get launchUnavailable => 'Couldn’t open your photos';

  @override
  String get launchBroken => 'Can’t be read';

  @override
  String get iconShortcutRow => 'Picture shortcut';

  @override
  String get iconShortcutRowSubtitle => 'Your own picture on the home screen';

  @override
  String get iconShortcutPick => 'Choose a picture';

  @override
  String get iconShortcutChange => 'Another picture';

  @override
  String get iconShortcutHint => 'Drag or pinch to fit';

  @override
  String get iconShortcutName => 'Name';

  @override
  String get iconShortcutAdd => 'Add to home screen';

  @override
  String get iconShortcutNote =>
      'Android doesn’t let an app use any picture as its icon, so this adds a separate shortcut that opens DSH Go. Some home screens put a small badge on its corner.';

  @override
  String get iconShortcutAdded => 'Added to your home screen';

  @override
  String get iconShortcutConfirm => 'Confirm in the dialog that appears';

  @override
  String get iconShortcutNoDialog => 'No dialog? Allow DSH Go to create home screen shortcuts in system settings.';

  @override
  String get iconShortcutSettings => 'Settings';

  @override
  String get iconShortcutUnsupported => 'This home screen doesn’t take shortcuts';

  @override
  String get iconShortcutFailed => 'Couldn’t add it. Try again later.';

  @override
  String get searchKwLaunchScreen => 'splash,startup,launch animation,opening screen,launch sound,launch video';

  @override
  String get searchKwIconShortcut => 'shortcut,custom icon,home screen picture';

  @override
  String get linuxTitle => 'Linux environment';

  @override
  String get linuxSubtitle => 'Run gh, Python, git and other command-line tools on this phone';

  @override
  String get linuxSwitch => 'Turn on Linux';

  @override
  String get linuxStatus => 'Status';

  @override
  String get linuxFirstHint =>
      'First start downloads a ~3.5 MB base system (1–2 min). After that, it starts in seconds.';

  @override
  String get linuxMemoryNote =>
      'Uses ~100 MB+ extra memory while on. Turning it off frees that memory, and you\'ll need to reopen the app to turn it back on.';

  @override
  String get linuxStateOn => 'On';

  @override
  String get linuxStateOff => 'Off';

  @override
  String get linuxStateInstalling => 'Getting ready';

  @override
  String get linuxStateStopping => 'Turning off';

  @override
  String get linuxStateFailed => 'Failed';

  @override
  String get linuxStateUnavailable => 'Unavailable';

  @override
  String get linuxStageDownload => 'Downloading the base system';

  @override
  String get linuxStageDisk => 'Preparing disks';

  @override
  String get linuxStageBoot => 'Starting';

  @override
  String get linuxStageTools => 'Installing tools';

  @override
  String get linuxEngineOffline => 'The on-device engine isn’t running. Start it, then turn Linux on.';

  @override
  String get linuxRequestFailed => 'Couldn’t reach the engine. Try again in a moment.';

  @override
  String get linuxRestartRequired => 'Linux has stopped. Reopen the app to turn it on again.';

  @override
  String get linuxReopenApp => 'Reopen app';

  @override
  String get linuxReopenFailed => 'Couldn\'t reopen the app. Quit it and open it again.';

  @override
  String linuxErrorWithCode(String code) {
    return 'Couldn’t turn on: $code';
  }

  @override
  String get linuxReinstall => 'Reinstall Linux';

  @override
  String get linuxReinstallHint => 'Deletes everything inside Linux; turning it on again installs it fresh';

  @override
  String get linuxReinstallAfterRestart =>
      'Linux has already run in this session. Quit and reopen the app to reinstall';

  @override
  String get linuxReinstallTitle => 'Reinstall Linux?';

  @override
  String get linuxReinstallBody =>
      'Clears everything inside Linux: installed software, Python packages, Linux-only files, and signed-in accounts (like gh). Chat workspace files stay safe.\n\nThe switch stays off; turning it on again downloads a fresh copy.';

  @override
  String linuxRetainedRefused(String code) {
    return 'Existing Linux data is no longer compatible (often after an app update) and won’t be overwritten automatically. Tap “Reinstall Linux” to clear it, then turn Linux on again. ($code)';
  }

  @override
  String get linuxReinstallRestart =>
      'Linux has already run in this session, so its files may still be in use. Quit and reopen the app, then tap “Reinstall Linux”.';

  @override
  String linuxReinstallFailed(String code) {
    return 'Couldn’t reinstall: $code';
  }

  @override
  String get linuxProxyTitle => 'Network proxy';

  @override
  String get linuxProxyFooter =>
      'Applies only to commands inside Linux. Gitee, Huawei Cloud and other mirrors in China always connect directly.';

  @override
  String get linuxProxyMode => 'Mode';

  @override
  String get linuxProxyInherit => 'Same as app';

  @override
  String get linuxProxyDirect => 'No proxy';

  @override
  String get linuxProxyManual => 'Manual';

  @override
  String get linuxProxyHttp => 'HTTP proxy';

  @override
  String get linuxProxyHttps => 'HTTPS proxy';

  @override
  String get linuxProxyNoProxy => 'Bypass for';

  @override
  String get linuxProxyUnset => 'Not set';

  @override
  String get linuxProxySameAsHttp => 'Same as HTTP';

  @override
  String get linuxProxyLoopbackNote => '127.0.0.1 means this phone, not your computer.';

  @override
  String get linuxProxyUrlInvalid =>
      'Enter an address starting with http:// or https://, such as http://127.0.0.1:7890';

  @override
  String get searchKwLinux => 'Linux,terminal,command line,virtual machine,gh,GitHub CLI,python,pip,proxy';

  @override
  String get liveThinking => 'Thinking';

  @override
  String get liveWorking => 'Working';

  @override
  String get liveJuggling => 'Subagents at work';

  @override
  String get liveSweeping => 'Compacting the context';

  @override
  String liveRunsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count chats running',
      one: '1 chat running',
    );
    return '$_temp0';
  }

  @override
  String get liveChipThinking => 'Thinking';

  @override
  String get liveChipWorking => 'Working';

  @override
  String get liveChipJuggling => 'Helpers';

  @override
  String get liveChipSweeping => 'Tidying';

  @override
  String get liveChipApproval => 'Approve';

  @override
  String get liveChipQuestion => 'Reply';

  @override
  String get liveChipDone => 'Done';

  @override
  String get liveChipFailed => 'Failed';

  @override
  String get liveFocusChipThinking => 'Think';

  @override
  String get liveFocusChipWorking => 'Work';

  @override
  String get liveFocusChipJuggling => 'Help';

  @override
  String get liveFocusChipSweeping => 'Tidy';

  @override
  String get liveFocusChipApproval => 'Wait';

  @override
  String get liveFocusChipQuestion => 'Ask';

  @override
  String get liveFocusChipDone => 'Done';

  @override
  String get liveFocusChipFailed => 'Fail';

  @override
  String get liveApprove => 'Allow';

  @override
  String get liveDecline => 'Deny';

  @override
  String get livePublicRunning => 'DSH is working';

  @override
  String get livePublicWaiting => 'DSH is waiting for you';

  @override
  String get livePublicDone => 'DSH is done';

  @override
  String get livePublicFailed => 'DSH ran into an error';

  @override
  String get liveSettingsTitle => 'Live activity';

  @override
  String get liveSettingsSwitch => 'Show live activity';

  @override
  String get liveSettingsSubtitle =>
      'Show progress in the status bar, lock screen, or island while DSH works, waits on you, or controls the phone';

  @override
  String get liveSettingsFooter =>
      'Uses Android 16 Live Updates and HyperOS Focus: supported on Pixel, OPPO/OnePlus/realme ColorOS 16 (Fluid Cloud), Honor MagicOS 10 (Magic Capsule), Xiaomi/Redmi HyperOS 3.1+ (Super Island) & Focus, Samsung One UI 8+ (Now Bar), and global vivo OriginOS 6.';

  @override
  String get liveUnsupported => 'Not supported on this system';

  @override
  String get liveBlockedTitle => 'Live Activities are off';

  @override
  String get liveBlockedText =>
      'Enable Live Activities for DSH Go in system settings (called “Live Alerts” on some phones).';

  @override
  String get liveBlockedTextXiaomi =>
      'Enable Live Activities or Focus Notifications (Super Island) for DSH Go in system settings.';

  @override
  String get liveBlockedTextOppo => 'Enable Live Alerts (Fluid Cloud) for DSH Go in system settings.';

  @override
  String get liveBlockedTextHonor => 'Enable Magic Capsule (Live Activities) for DSH Go in system settings.';

  @override
  String get liveBlockedTextSamsung => 'Enable Live notifications (Now Bar) for DSH Go in system settings.';

  @override
  String get liveChannelBlockedTitle => 'Live activity channel is off or muted';

  @override
  String get liveChannelBlockedText =>
      'Enable the “Live activity” channel in system notification settings and set importance to Default or higher.';

  @override
  String get liveFocusBlockedTitle => 'HyperOS Focus Notifications are off';

  @override
  String get liveFocusBlockedText =>
      'Enable Focus Notifications or Super Island for DSH Go in system notification settings.';

  @override
  String get liveDiagBackendAndroid16 => 'Android 16 Live Updates';

  @override
  String get liveDiagBackendFocus => 'HyperOS Focus';

  @override
  String get liveDiagBackendBoth => 'Android 16 Live Updates + HyperOS Focus';

  @override
  String get liveDiagBackendIos => 'ActivityKit Dynamic Island';

  @override
  String get liveDiagBackendNone => 'No system live activity backend';

  @override
  String get liveDiagAllowed => 'Ready';

  @override
  String get liveDiagChannelMuted => 'Channel off or muted';

  @override
  String get liveDiagPermissionOff => 'Permission off';

  @override
  String get liveDiagFocusOff => 'Focus off';

  @override
  String get liveStop => 'Stop';

  @override
  String get liveStale => 'Not updating · open the app';

  @override
  String get liveIosSubtitle => 'Show your pet, progress, and timer on the Dynamic Island and lock screen';

  @override
  String get liveIosFooter =>
      'Requires iOS 16.2+ (Dynamic Island or lock screen; titles stay hidden on lock screen). iOS 17+ lets you stop a turn from the card; suspended apps show “Not updating”.';

  @override
  String get liveIosUnsupported => 'Needs iOS 16.2 or later';

  @override
  String get liveIosBlockedText => 'Turn on Live Activities in Settings → DSH Go';

  @override
  String get localeTitle => 'Language';

  @override
  String get localeSystem => 'System';

  @override
  String get localeZh => '简体中文';

  @override
  String get localeEn => 'English';

  @override
  String get localEnvChooseTitle => 'Where should DSH run?';

  @override
  String get localEnvChooseMessage => 'You can change this later in Settings';

  @override
  String localEnvThisPhoneDetail(int storage, int memory) {
    return '$storage MB storage · $memory MB memory';
  }

  @override
  String localEnvThisPhoneDetailShort(int memory) {
    return '$memory MB memory while running';
  }

  @override
  String localEnvLowStorage(int needed) {
    return 'Needs about $needed MB free';
  }

  @override
  String get localEnvRemoteDetail => 'Use DSH on your computer or server';

  @override
  String get localEnvUnavailable => 'DSH can\'t run on this device yet';

  @override
  String get localEnvUnsupported => 'Not supported';

  @override
  String get localEnvRecommended => 'Recommended';

  @override
  String get localEnvInstallTitle => 'Install on this phone';

  @override
  String get localEnvInstallMessage => 'Run DSH right on this phone';

  @override
  String localEnvFactStorage(int storage) {
    return 'About $storage MB of storage';
  }

  @override
  String localEnvFactMemory(int memory) {
    return 'About $memory MB of memory while running';
  }

  @override
  String get localEnvUseRemote => 'Use a remote host instead';

  @override
  String get localEnvNotInstalled => 'Not installed on this phone';

  @override
  String get localEnvUninstall => 'Uninstall runtime';

  @override
  String get localEnvUninstallHint => 'Free up storage';

  @override
  String get localEnvUninstallTitle => 'Uninstall the runtime?';

  @override
  String get localEnvUninstallBody =>
      'Chats, workspaces, plugins, settings, interface settings and skills on this phone will be deleted.';

  @override
  String get localEnvUninstallConfirm => 'Uninstall';

  @override
  String get localEnvUninstallFailed => 'Couldn’t uninstall. Try again.';

  @override
  String get localEnvPhoneNeedsRuntime => 'Available after installing on this phone';

  @override
  String get localEnvSignInNeedsRuntime => 'Needs DSH on this phone';

  @override
  String get localEnvSignInInstallFirst => 'Install it to sign in';

  @override
  String get engineStartReopensApp =>
      'The engine starts once each time the app opens, so starting it again reopens the app.';

  @override
  String get engineReopenFailed => 'The engine needs the app reopened before it can start again. Please reopen it.';

  @override
  String get engineCapShell => 'Command line';

  @override
  String engineCapShellBuiltin(int count) {
    return '$count built-in commands';
  }

  @override
  String get engineCapShellSystem => 'System';

  @override
  String get engineCapNodeScripts => 'Node scripts';

  @override
  String get engineCapMarket => 'Market plugins';

  @override
  String get engineCapBackground => 'In the background';

  @override
  String get engineCapMayFreeze => 'May be paused by the system';

  @override
  String get engineCapKeepsRunning => 'Keeps running';

  @override
  String get engineCapYes => 'Available';

  @override
  String get engineCapNone => 'Unavailable';

  @override
  String get marketInstallRefused => 'This engine can\'t install market plugins';

  @override
  String get localEnvChooseUseTitle => 'How will you use dsh-Go?';

  @override
  String get localEnvTavernTitle => 'Chat with characters';

  @override
  String get localEnvTavernDetail => 'Bring DeepSeek chats over here too · nothing to install';

  @override
  String get marketDisclaimerTitle => 'Plugin marketplace risks and disclaimer';

  @override
  String get marketDisclaimerBody =>
      'Third-party plugins are submitted and maintained by their developers. Being listed or passing automated checks is not an official DSH Go endorsement or a guarantee of security, privacy, or compatibility. External links, promotions, and paid services within plugins are not official DSH Go services.\n\nPlugins may connect to the internet, load remote content, or read, change, and transmit data within the permissions they run with. Before installing or updating, check the developer, source, permissions, and privacy information. Do not share passwords, API keys, or other sensitive information with untrusted plugins, or sign in or pay through unfamiliar links.\n\nThird-party developers are responsible for their plugins and services as required by law. This disclaimer does not limit your legal rights or exclude any liability DSH Go has under applicable law. If something looks wrong, disable the plugin and report its name, version, and what happened through the project’s feedback channels. Do not include keys or unredacted logs.';

  @override
  String get marketDisclaimerLeave => 'Not now';

  @override
  String get marketDisclaimerAccept => 'I’ve read this. Continue';

  @override
  String get marketSectionOfficial => 'Official';

  @override
  String get marketSectionAdapted => 'Made for DSH Go';

  @override
  String get marketSectionAll => 'All';

  @override
  String get marketSectionLoading => 'Loading…';

  @override
  String get marketSectionFailed => 'The official catalogue didn\'t load';

  @override
  String get marketSectionEmpty => 'None yet';

  @override
  String get marketTierOfficial => 'Official';

  @override
  String get marketTierAdapted => 'Made for DSH Go';

  @override
  String get marketRiskMedium => 'Medium risk';

  @override
  String get marketRiskHigh => 'High risk';

  @override
  String get marketFlagInstallScripts => 'Runs install scripts';

  @override
  String get marketFlagInstallScriptsBody =>
      'Runs the package\'s own scripts while installing (preinstall, install or postinstall)';

  @override
  String get marketFlagNativeCode => 'Native code';

  @override
  String get marketFlagNativeCodeBody =>
      'Contains compiled native code (.node, binding.gyp or binaries) that can\'t be read as source';

  @override
  String get marketFlagShell => 'Runs commands';

  @override
  String get marketFlagShellBody => 'Its code runs system commands (child_process)';

  @override
  String get marketFlagNetwork => 'Network access';

  @override
  String get marketFlagNetworkBody => 'Its code makes network requests (fetch, http, WebSocket)';

  @override
  String get marketFlagFilesystem => 'Writes outside the workspace';

  @override
  String get marketFlagFilesystemBody => 'Writes to paths outside the workspace';

  @override
  String get marketFlagObfuscated => 'Hard to review';

  @override
  String get marketFlagObfuscatedBody => 'Has large minified or obfuscated files; hard to tell what they do';

  @override
  String get marketFlagNotAdapted => 'Not made for DSH Go';

  @override
  String get marketFlagNotAdaptedBody => 'Declares no DSH Go native protocol, so it has no native screens in the app';

  @override
  String get marketFlagOtherBody => 'Another trait the automatic checks reported';

  @override
  String get marketChecksTitle => 'Automatic checks';

  @override
  String get marketChecksClean => 'No risky traits found';

  @override
  String get marketChecksNote => 'Traits the automatic checks found; they don\'t mean the plugin is malicious';

  @override
  String marketCheckedOn(String date) {
    return 'Checked $date';
  }

  @override
  String marketScreenshot(int index) {
    return 'Screenshot $index';
  }

  @override
  String marketRiskConfirmTitle(String name) {
    return '$name has risky traits';
  }

  @override
  String get marketRiskConfirmAction => 'Install anyway';

  @override
  String get marketPinnedVersion => 'Pinned version';

  @override
  String get marketRequiresApp => 'Requires DSH Go';

  @override
  String marketNeedsApp(String version) {
    return 'Needs DSH Go $version or later';
  }

  @override
  String get marketUpdateAvailable => 'Update available';

  @override
  String get marketBlockedTitle => 'This version was withdrawn';

  @override
  String marketBlockedMessage(String version) {
    return 'The installed $version was withdrawn from the plugin market. Uninstalling it is recommended.';
  }

  @override
  String get marketBlockedRow => 'Withdrawn version: uninstall recommended';

  @override
  String get marketBlockedBadge => 'Withdrawn';

  @override
  String get marketVerifying => 'Checking the version…';

  @override
  String get marketMismatchTitle => 'Version check failed';

  @override
  String marketMismatchMessage(String version) {
    return '$version on npm isn\'t the package the plugin market checked. Nothing was installed.';
  }

  @override
  String get marketSubmit => 'Submit a plugin';

  @override
  String get marketSubmitHint => 'On GitHub; listed once the automatic checks pass';

  @override
  String marketLinkNotFound(String name) {
    return '$name isn\'t in the plugin market';
  }

  @override
  String get marketVerificationUnavailableTitle => 'Could not verify the version';

  @override
  String get marketVerificationUnavailableBody =>
      'npm did not return integrity information. Installation has not started. Check your connection and try again.';

  @override
  String marketCombinedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count plugins', one: '1 plugin');
    return '$_temp0';
  }

  @override
  String get marketViewOfficial => 'DSH Go Market';

  @override
  String get marketViewCommunity => 'Community';

  @override
  String get marketAllCategories => 'All categories';

  @override
  String get marketResetFilters => 'Reset filters';

  @override
  String get marketNoFilteredPlugins => 'No matching plugins';

  @override
  String get marketSourcePro => 'DSH Market Pro';

  @override
  String get marketSourceDshfind => 'dshfind';

  @override
  String get marketSwitchSource => 'Switch source';

  @override
  String get marketSourceNotePro =>
      'Third-party community directory maintained by Bruce Van (MIT). Not an official DSH Go service; listing is not a security review.';

  @override
  String get marketSourceNoteDshfind =>
      'Third-party community directory from dshfind. Not an official DSH Go service; listing is not a security review.';

  @override
  String get marketOfficialEmpty => 'No plugins in the official market yet';

  @override
  String get marketTagsTitle => 'Tags';

  @override
  String get marketFeaturesTitle => 'DSH Go features';

  @override
  String get marketFeatureNativeSlots => 'Native slots';

  @override
  String get marketFeatureNativeCards => 'Native cards';

  @override
  String get marketFeatureMedia => 'Media generation';

  @override
  String get marketFeatureSettingsPage => 'Native settings';

  @override
  String get marketGitBadge => 'Git';

  @override
  String get marketGitInstallNote => 'This plugin installs from a Git repository and requires access to GitHub.';

  @override
  String get marketSortLabel => 'Sort';

  @override
  String get marketSortDefault => 'Default';

  @override
  String get marketSortTrending => 'Trending';

  @override
  String get marketSortDownloads => 'Most installed';

  @override
  String get marketSortLikes => 'Most liked';

  @override
  String get marketSortNewest => 'Newest';

  @override
  String get marketStatsDownloads => 'Installs';

  @override
  String get marketStatsLikes => 'Likes';

  @override
  String get marketLikeAction => 'Like';

  @override
  String get marketLikedAction => 'Liked';

  @override
  String get marketLikeRateLimited => 'Too many requests. Try again shortly.';

  @override
  String get marketLikeFailed => 'Couldn\'t save. Try again later.';

  @override
  String get marketReactionsTitle => 'Community impressions';

  @override
  String get marketReactionsHint => 'Pick up to 2';

  @override
  String get marketReactionsLimitNotice => 'You can choose up to 2 tags';

  @override
  String get marketReactionStable => 'Reliable';

  @override
  String get marketReactionAdapted => 'Well adapted';

  @override
  String get marketReactionUseful => 'Useful';

  @override
  String get marketReactionCute => 'Great look';

  @override
  String get marketReactionPolished => 'Polished';

  @override
  String get marketReactionFun => 'Fun';

  @override
  String get mcpAddTitle => 'Add MCP server';

  @override
  String get mcpImport => 'Import from Codex / Claude Code';

  @override
  String get mcpOff => 'Off';

  @override
  String get mcpUnrecognized => 'Unrecognized entry; edit it on the host';

  @override
  String get mcpNotEditable => 'A connector provides this server, so it can’t be edited here';

  @override
  String get mcpEnableFailed => 'Couldn’t switch on the Connectors plugin';

  @override
  String get mcpUnsupported => 'This host’s DSH can’t manage MCP servers here';

  @override
  String get mcpChangedElsewhere => 'This server was just changed elsewhere. Close it and open it again';

  @override
  String get mcpConflict => 'The server list just changed. Try again';

  @override
  String get mcpSignIn => 'Sign-in';

  @override
  String get mcpNameHint => 'Letters, digits, - or _, up to 32 characters';

  @override
  String get mcpNameFixed => 'The name can’t change after saving';

  @override
  String get mcpNameRequired => 'Enter a name';

  @override
  String get mcpTransport => 'Connection';

  @override
  String get mcpTransportHttp => 'Remote URL';

  @override
  String get mcpTransportStdio => 'Local command';

  @override
  String get mcpCommandHelp => 'The command runs on the host with your permissions, outside the sandbox';

  @override
  String get mcpUrl => 'URL';

  @override
  String get mcpUrlRequired => 'Enter the server URL';

  @override
  String get mcpHeaders => 'Headers';

  @override
  String get mcpHeaderAdd => 'Add header';

  @override
  String get mcpCommand => 'Command';

  @override
  String get mcpCommandRequired => 'Enter a command';

  @override
  String mcpArg(int index) {
    return 'Argument $index';
  }

  @override
  String get mcpArgAdd => 'Add argument';

  @override
  String get mcpEnv => 'Environment variables';

  @override
  String get mcpEnvAdd => 'Add variable';

  @override
  String get mcpCwd => 'Working directory';

  @override
  String get mcpCwdHint => 'Blank: the host’s default';

  @override
  String get mcpRowValue => 'Value';

  @override
  String get mcpRowSecret => 'Secret';

  @override
  String get mcpRowSecretHelp => 'Values marked secret go to the host’s credentials; the config keeps only a reference';

  @override
  String get mcpSecretKept => 'Saved. Leave blank to keep it';

  @override
  String get mcpAuth => 'Authentication';

  @override
  String get mcpAuthNone => 'None';

  @override
  String get mcpAuthToken => 'Token';

  @override
  String get mcpToken => 'Bearer token';

  @override
  String get mcpTokenRequired => 'Enter a token';

  @override
  String get mcpClientId => 'Client ID (optional)';

  @override
  String get mcpScope => 'Scope (optional)';

  @override
  String get mcpOAuthHelp => 'Once it’s saved and on, sign in right on this page';

  @override
  String get mcpInheritedNote => 'A plugin adds this server: it can be edited or switched off, not deleted';

  @override
  String get mcpDelete => 'Delete server';

  @override
  String mcpDeleteTitle(String name) {
    return 'Delete “$name”?';
  }

  @override
  String get mcpDeleteBody => 'Its stored secrets and OAuth grant go with it';

  @override
  String get mcpProblemNameInvalid => 'Use letters, digits, - and _ only, up to 32 characters';

  @override
  String get mcpProblemNameTaken => 'A server with this name already exists (case, - and _ don’t count)';

  @override
  String get mcpProblemUrlInvalid => 'The URL must start with http:// or https://';

  @override
  String get mcpProblemRowKeyMissing => 'Every row needs a name';

  @override
  String get mcpProblemRowKeyReserved => 'A row can’t be named __jsExpr';

  @override
  String get mcpProblemRowKeyDuplicate => 'Two rows share a name (case, - and _ don’t count)';

  @override
  String get mcpProblemRowSecretMissing => 'A row marked secret needs a value';

  @override
  String get mcpProblemAuthorizationHeader => 'With a token or OAuth, leave out the Authorization header';

  @override
  String get mcpProblemNameOAuth =>
      'With OAuth, the name uses lowercase letters, digits and - and starts with a letter';

  @override
  String get mcpImportTitle => 'Import MCP servers';

  @override
  String get mcpImportNote =>
      'Only the name and the URL or command come along; set headers, tokens, OAuth and environment variables on the server afterwards';

  @override
  String mcpImportMissing(String path) {
    return 'No file at $path';
  }

  @override
  String mcpImportUnreadable(String path) {
    return 'Couldn’t read $path';
  }

  @override
  String get mcpImportEmpty => 'It holds no MCP servers';

  @override
  String mcpImportAction(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Import $count',
      one: 'Import 1',
      zero: 'Import',
    );
    return '$_temp0';
  }

  @override
  String mcpImportDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Imported $count servers',
      one: 'Imported 1 server',
    );
    return '$_temp0';
  }

  @override
  String get mcpImportDisabled => 'Off in its source';

  @override
  String mcpImportProject(String project) {
    return 'Project $project only';
  }

  @override
  String get mcpImportImported => 'Imported';

  @override
  String get mcpImportSkipped => 'Not imported: it changed after it was read';

  @override
  String mcpImportFailedItem(String message) {
    return 'Not finished: $message';
  }

  @override
  String get mcpBlockedAppEntry => 'The Codex app provides it, and it runs only in Codex';

  @override
  String get mcpBlockedTemplate => 'It holds a \${…} expression DSH can’t keep';

  @override
  String get mcpBlockedDirectory => 'Its project folder no longer exists';

  @override
  String mcpBlockedTransport(String detail) {
    return 'The $detail connection type isn’t supported';
  }

  @override
  String mcpBlockedEnvironment(String detail) {
    return 'It runs in the Codex environment $detail, not on this host';
  }

  @override
  String mcpBlockedEntry(String detail) {
    return 'The $detail setting is missing or unusable';
  }

  @override
  String mcpBlockedNameTaken(String detail) {
    return 'Its name clashes with the server “$detail”';
  }

  @override
  String get mcpBlockedDraft => 'DSH doesn’t accept this configuration:';

  @override
  String get connectorsOfficial => 'Official connectors';

  @override
  String get connectorFeishu => 'Feishu';

  @override
  String get connectorWecom => 'WeCom';

  @override
  String get connectorDingtalk => 'DingTalk';

  @override
  String get connectorTencentMeeting => 'Tencent Meeting';

  @override
  String get connectorTencentDocs => 'Tencent Docs';

  @override
  String get connectorFeishuHint => 'Use Feishu documents, messages and other authorized features in conversations';

  @override
  String get connectorWecomHint => 'Use WeCom docs, calendar, meetings, to-dos and messages in conversations';

  @override
  String get connectorDingtalkHint =>
      'Use DingTalk calendar, to-dos, docs, AI tables, group chats and contacts in conversations';

  @override
  String get connectorTencentMeetingHint =>
      'Use Tencent Meeting meetings, recordings, minutes and reports in conversations';

  @override
  String get connectorNotionHint => 'Use Notion pages, databases and other authorized content in conversations';

  @override
  String get connectorTencentDocsHint => 'Use the Tencent Docs content you can access in conversations';

  @override
  String get connectorLinearHint => 'Use Linear issues, projects and comments in conversations';

  @override
  String connectorStillRemoving(String title) {
    return '$title is still being removed. Install it once that finishes';
  }

  @override
  String get mcpHostAdd => 'Add to host settings';

  @override
  String get mcpHostAddHint => 'Set how tools load, timeouts and reconnecting';

  @override
  String get mcpHostHint => 'An MCP server written in the host\'s settings. Changes apply at once.';

  @override
  String get mcpHostPlainValues =>
      'Headers and environment variables are stored as is in the host settings, not in the credential store. For tokens, use Add MCP server.';

  @override
  String get mcpHeaderLines => 'One per line, Name: value';

  @override
  String get mcpArgs => 'Arguments';

  @override
  String get mcpArgLines => 'One argument per line';

  @override
  String get mcpEnvLines => 'One per line, NAME=value';

  @override
  String get mcpToolLoading => 'Tool loading';

  @override
  String get mcpToolLoadingEager => 'All at start';

  @override
  String get mcpToolLoadingOnDemand => 'When needed';

  @override
  String get mcpToolLoadingHint =>
      'For servers with many tools, load them when needed: the model sees a catalog first and fetches a tool when it uses it.';

  @override
  String get mcpTimeouts => 'Timeouts (seconds)';

  @override
  String get mcpDefaultsHint => 'Leave a field empty to use the value shown faintly in it.';

  @override
  String get mcpTimeoutToolCall => 'Each tool call';

  @override
  String get mcpTimeoutStartup => 'Startup';

  @override
  String get mcpTimeoutClose => 'Shutdown';

  @override
  String get mcpReconnect => 'Reconnecting';

  @override
  String get mcpReconnectOn => 'Reconnect when the connection drops';

  @override
  String get mcpReconnectAttempts => 'Most attempts';

  @override
  String get mcpReconnectFirst => 'First wait (seconds)';

  @override
  String get mcpReconnectLongest => 'Longest wait (seconds)';

  @override
  String get mcpUseOAuth => 'Sign in with OAuth';

  @override
  String get mcpHostOAuthHelp =>
      'Only the OAuth options are set here. To sign in from the app, add the server with Add MCP server';

  @override
  String get mcpOAuthRequestTimeout => 'Request timeout (seconds)';

  @override
  String get mcpOAuthWait => 'Authorization wait (seconds)';

  @override
  String get mcpOpenAuthorization => 'Open the authorization page';

  @override
  String get mcpHostInherited =>
      'This server comes from the host\'s defaults: it can be changed or switched off, not deleted';

  @override
  String get mcpHostDeleteBody => 'It is removed from the host settings. A saved OAuth authorization stays';

  @override
  String get mcpWholeNumber => 'Attempts must be a whole number above 0';

  @override
  String get mcpPositiveSeconds => 'Times must be seconds above 0';

  @override
  String get mcpSecondsTooLong => 'That is too long: about 24 days at most';

  @override
  String get mcpAdvanced => 'Advanced';

  @override
  String get mcpAdvancedHint => 'How tools load, timeouts and reconnecting';

  @override
  String get mcpAdvancedUnavailable =>
      'These can\'t be changed now: the server isn\'t running, or this host doesn\'t support it yet.';

  @override
  String get mcpAdvancedReadOnly => 'On this host these can only be viewed, not changed from the app.';

  @override
  String get mcpReconnectOrder => 'The first wait can\'t be longer than the longest wait';

  @override
  String get mediaGenerateTile => 'Create';

  @override
  String get mediaAiGenerated => 'AI-generated';

  @override
  String mediaCostEstimate(String amount) {
    return 'About $amount';
  }

  @override
  String mediaSavedCount(int count) {
    return 'Saved $count to Photos';
  }

  @override
  String get mediaRegenerate => 'Regenerate';

  @override
  String get mediaCopyPrompt => 'Copy prompt';

  @override
  String get mediaFileGone => 'File is gone';

  @override
  String get mediaKindImage => 'Image';

  @override
  String get mediaKindVideo => 'Video';

  @override
  String get mediaTitleImage => 'New image';

  @override
  String get mediaTitleVideo => 'New video';

  @override
  String get mediaOpenElsewhere => 'Open in another app';

  @override
  String get mediaShowInFiles => 'Show in files';

  @override
  String get mediaGenerating => 'Generating';

  @override
  String mediaGeneratingProgress(String progress) {
    return 'Generating · $progress';
  }

  @override
  String get mediaCancelled => 'Cancelled';

  @override
  String get mediaNotGenerated => 'Not created';

  @override
  String mediaPartial(int done, int total) {
    return '$done of $total';
  }

  @override
  String mediaCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count images', one: '1 image');
    return '$_temp0';
  }

  @override
  String mediaSeconds(int seconds) {
    return '$seconds s';
  }

  @override
  String mediaImageOf(int index, int count) {
    return 'Image $index of $count';
  }

  @override
  String mediaPageOf(int index, int count) {
    return '$index / $count';
  }

  @override
  String get mediaErrorPolicyInput => 'The description didn\'t pass content review';

  @override
  String get mediaErrorPolicyOutput => 'The result didn\'t pass content review';

  @override
  String get mediaErrorAuth => 'Service not authorized';

  @override
  String get mediaErrorBalance => 'Insufficient balance';

  @override
  String get mediaErrorQuota => 'Today\'s limit is used up';

  @override
  String get mediaErrorUnavailable => 'Service unavailable for now';

  @override
  String get mediaErrorExpired => 'The result expired';

  @override
  String get mediaErrorGeneric => 'Couldn\'t create it';

  @override
  String get mediaVary => 'Vary';

  @override
  String get mediaEdit => 'Edit';

  @override
  String get mediaRevise => 'Revise';

  @override
  String get mediaUpscale => 'Upscale';

  @override
  String get mediaMakeVideo => 'Make a video';

  @override
  String get mediaDetailModel => 'Model';

  @override
  String get mediaDetailSize => 'Size';

  @override
  String get mediaDetailCost => 'Cost';

  @override
  String get mediaDetailProvenance => 'Provenance';

  @override
  String get mediaDetailFile => 'File';

  @override
  String mediaOriginalPrompt(String text) {
    return 'Original: $text';
  }

  @override
  String get mediaProvenanceC2pa => 'C2PA';

  @override
  String get mediaProvenanceImplicit => 'Embedded';

  @override
  String get mediaProvenanceVisible => 'Visible mark';

  @override
  String get mediaModeExit => 'Leave create mode';

  @override
  String mediaModeLabel(String summary) {
    return 'Create settings: $summary';
  }

  @override
  String get mediaParamModel => 'Model';

  @override
  String get mediaParamAspect => 'Aspect';

  @override
  String get mediaParamCount => 'Number';

  @override
  String get mediaParamQuality => 'Quality';

  @override
  String get mediaParamDuration => 'Length';

  @override
  String get mediaQualityAuto => 'Auto';

  @override
  String get mediaQualityStandard => 'Standard';

  @override
  String get mediaQualityHigh => 'HD';

  @override
  String get mediaQuality4k => '4K';

  @override
  String get mediaQualityLevelLow => 'Low';

  @override
  String get mediaQualityLevelMedium => 'Medium';

  @override
  String get mediaQualityLevelHigh => 'High';

  @override
  String get mediaModelPick => 'Choose';

  @override
  String get mediaPickModelFirst => 'Choose a model first';

  @override
  String mediaPricePerImage(String price) {
    return '$price / image';
  }

  @override
  String mediaPricePerSecond(String price) {
    return '$price / s';
  }

  @override
  String get mediaManageModels => 'Manage';

  @override
  String get mediaHintImage => 'Describe the picture…';

  @override
  String get mediaHintVideo => 'Describe the scene and the shot…';

  @override
  String get mediaHintEdit => 'How should it change…';

  @override
  String get mediaFirstFrame => 'First';

  @override
  String get mediaLastFrame => 'Last';

  @override
  String get mediaNoLastFrame => 'This model takes no last frame';

  @override
  String get mediaNoRefs => 'This model takes no reference images';

  @override
  String mediaRefLimit(int count) {
    return 'Up to $count reference images';
  }

  @override
  String get mediaNoDescription => 'Describe it first';

  @override
  String get mediaDescriptionTooLong => 'Too long to generate. Shorten the description';

  @override
  String get mediaInstallTitle => 'Images and video';

  @override
  String get mediaInstallBody => 'This host has no image and video plugin yet';

  @override
  String get mediaInstallAction => 'Install on this host';

  @override
  String get mediaUnavailableTitle => 'Generation mode unavailable';

  @override
  String get mediaUnavailableBody =>
      'The image and video plugin on this host isn\'t compatible. You can still describe what you want in chat.';

  @override
  String get mediaUnavailableAction => 'Manage plugins';

  @override
  String get mediaSettingsTitle => 'Images and video';

  @override
  String get searchKwMediaGeneration =>
      'image generation,text to image,video generation,AI art,generate images,generate video';

  @override
  String get mediaSettingsDefaults => 'Defaults';

  @override
  String get mediaSettingsLegacyDefault => 'Older general default';

  @override
  String get mediaSettingsLegacyDefaultHint => 'The 0.2.x setting; used when a kind has no default of its own';

  @override
  String get mediaSettingsLegacyDefaultStale => 'Its service is unavailable; clear it so generation does not fail';

  @override
  String get mediaSettingsLegacyDefaultClear => 'Clear the older general default';

  @override
  String get mediaSettingsDefaultModel => 'Default model';

  @override
  String get mediaSettingsDefaultFooterLegacy =>
      'An older plugin has one default model; update it to set images and video separately.';

  @override
  String get mediaSettingsDefaultsFooter =>
      'Choose a default model for images and for video; leave it on Auto to use the first available one.';

  @override
  String get mediaSettingsNoVideoModels => 'This host\'s catalogue has no video models yet';

  @override
  String get mediaSettingsServices => 'Services';

  @override
  String get mediaSettingsAddService => 'Add service';

  @override
  String get mediaSettingsAddServiceHint =>
      'Start from a provider preset; endpoint, protocol and models come filled in';

  @override
  String mediaSettingsServiceLimit(int count) {
    return 'Up to $count services';
  }

  @override
  String get mediaSettingsNoServices => 'No services yet. Add a provider to start making images or video.';

  @override
  String get mediaSettingsNoModels => 'No models selected';

  @override
  String get mediaSettingsKeyMissing => 'No API key';

  @override
  String get mediaSettingsCatalogMissing =>
      'The plugin on this host offers no model catalogue. Existing services can still be edited, but nothing can be added and no default chosen yet.';

  @override
  String get mediaSettingsCatalogBroken =>
      'The model catalogue can\'t be read (it may be an incompatible version). Existing services can still be edited, but nothing can be added and no default chosen yet.';

  @override
  String get mediaSettingsCatalogEmpty =>
      'The model catalogue has no models yet. Existing services can still be edited, but nothing can be added and no default chosen yet.';

  @override
  String get mediaSettingsNoPresets => 'There are no services to add from this catalogue yet.';

  @override
  String get mediaSettingsLimits => 'Request limits';

  @override
  String get mediaSettingsLimitsHint => 'Caps images and bytes per request; defaults are the plugin hard limits';

  @override
  String get mediaSettingsMaxImages => 'Images per request';

  @override
  String get mediaSettingsMaxImageBytes => 'Max bytes per original';

  @override
  String get mediaSettingsMaxResponseBytes => 'Max provider response bytes';

  @override
  String get mediaSettingsMaxTotalImageBytes => 'Max image bytes per request';

  @override
  String get mediaSettingsMaxVideoBytes => 'Max video bytes';

  @override
  String get mediaSettingsBudget => 'Cost protection';

  @override
  String get mediaSettingsDailyBudget => 'Daily budget (CNY)';

  @override
  String get mediaSettingsDailyBudgetHint => 'Resets on the Shanghai date; generation pauses once it\'s used up';

  @override
  String get mediaSettingsUnknownPriceHold => 'Hold per request when the price is unknown (CNY)';

  @override
  String get mediaSettingsUnknownPriceHoldHint => 'Reserved per request; not a cap the provider charges by';

  @override
  String get mediaSettingsApiKey => 'API key';

  @override
  String get mediaSettingsReuseKey => 'Reuse key';

  @override
  String get mediaSettingsReuseKeyHint =>
      'Images and video from one provider can share one API key; no need to enter it again.';

  @override
  String get mediaSettingsReuseKeyNone => 'No other service from this provider yet.';

  @override
  String get mediaSettingsReuseKeyShared => 'Shared';

  @override
  String get mediaSettingsModels => 'Models';

  @override
  String get mediaSettingsModelsEmpty => 'The catalogue has no models for this protocol';

  @override
  String get mediaSettingsModelKeepOne => 'Keep at least one model';

  @override
  String get mediaSettingsModelMissing => 'Not in the catalogue';

  @override
  String get mediaSettingsAdvanced => 'Advanced';

  @override
  String get mediaSettingsBaseUrl => 'API base URL';

  @override
  String get mediaSettingsBaseUrlInvalid => 'The address must start with https://';

  @override
  String get mediaSettingsProvider => 'Provider id';

  @override
  String get mediaSettingsKeyRef => 'Credential name';

  @override
  String get mediaSettingsKeyRefInvalid => 'Use letters, digits and underscores only';

  @override
  String get mediaSettingsResponseFormat => 'Response format';

  @override
  String get mediaSettingsResponseFormatAuto => 'By protocol';

  @override
  String get mediaSettingsServiceId => 'Service ID';

  @override
  String get mediaSettingsServiceGone => 'This service is gone';

  @override
  String get mediaSettingsServiceGoneBody => 'It may have been removed elsewhere. Go back to add it again.';

  @override
  String get mediaSettingsDelete => 'Delete service';

  @override
  String mediaSettingsDeleteTitle(String name) {
    return 'Delete “$name”?';
  }

  @override
  String get mediaSettingsDeleteBody =>
      'Only this host\'s service entry is removed; the API key is kept. Defaults pointing at it are cleared too.';

  @override
  String get mediaSettingsNoImageModels => 'The catalogue has no image models yet';

  @override
  String get mediaSettingsNoAvailableService => 'No service is ready yet (add one and enter its key)';

  @override
  String get mediaSettingsNoImageService => 'No image service is ready yet (add one and enter its key)';

  @override
  String get mediaSettingsNoVideoService => 'No video service is ready yet (add one and enter its key)';

  @override
  String get mediaSettingsKeyExternal => 'Managed by another setting; only referenced here';

  @override
  String get mediaSettingsEnabledHint => 'Turns this service off for generation';

  @override
  String get mediaConfigKeySaved => 'Saved · not verified';

  @override
  String get mediaConfigKeyUnknown => 'Status unavailable';

  @override
  String get mediaConfigKeyNote =>
      'Key status comes from the host. Saving doesn\'t verify your credentials or model access.';

  @override
  String mediaConfigConsumers(String services) {
    return 'Used by: $services. Changing or removing this key affects them all, and other host integrations may use it too.';
  }

  @override
  String get mediaConfigCheck => 'Check saved configuration';

  @override
  String get mediaConfigCheckNote =>
      'Checks your local config only—no network calls or charges.\n\nDoesn\'t verify keys, connectivity, balance, model access, or region; the host has the final say.';

  @override
  String get mediaConfigCheckReady => 'No local configuration issues found';

  @override
  String get mediaConfigCheckMissingKey => 'The host has not reported a saved key.';

  @override
  String get mediaConfigCheckModels =>
      'No models selected, or some are missing from the catalog or use another protocol.';

  @override
  String get mediaConfigCheckDisabled => 'This service is switched off.';

  @override
  String get mediaConfigUrlInvalid =>
      'Enter an HTTPS API root with a host—no credentials, query params, fragments, or spaces.';

  @override
  String get mediaConfigUrlEndpoint =>
      'This looks like a full endpoint. Enter just the API root—the host appends the rest.';

  @override
  String get mediaConfigUrlRoot => 'This protocol only needs the origin (https://host), with no API path.';

  @override
  String get mediaConfigUrlHint =>
      'Enter the API root, not a generation endpoint. Keep the prefix for OpenAI-compatible APIs (e.g. /v1).';

  @override
  String get mediaConfigPreview => 'Create request preview';

  @override
  String get mediaConfigPreviewNote =>
      'Shows the create/generate request only (edits and status checks may use other paths). Doesn\'t confirm connectivity or host acceptance.';

  @override
  String get mediaConfigPreviewUnavailable => 'Request path unavailable in this host catalogue.';

  @override
  String get mediaConfigTargetTitle => 'Reuse key at a different target?';

  @override
  String mediaConfigTargetBody(String before, String after) {
    return 'Target will change from $before to $after, and future requests may send your key there.\n\nOnly continue if you trust it; the host still validates this change.';
  }

  @override
  String get mediaConfigTargetConfirm => 'Trust target and continue';

  @override
  String get mediaVideoLoading => 'Loading video…';

  @override
  String get mediaVideoCannotPlay => 'This video could not be played here. Retry or open it in another app.';

  @override
  String get mediaVideoUnsupported =>
      'In-app video playback is not available in this build. Save the video or open it in another app.';

  @override
  String get mediaVideoPlay => 'Play';

  @override
  String get mediaVideoPause => 'Pause';

  @override
  String get mediaVideoSaveFailed => 'Couldn’t save the video. Try again.';

  @override
  String get mediaImageLoading => 'Loading image';

  @override
  String get mediaImageReload => 'Reload image';

  @override
  String get mediaImageReloadHint => 'Reads the file again; does not generate again or incur generation charges';

  @override
  String get mediaVideoNoPoster => 'Tap to play video';

  @override
  String mediaSavedFilesCount(int count) {
    return 'Saved $count files to gallery';
  }

  @override
  String get modeSheetTitle => 'Mode';

  @override
  String get modeKeyTooltip => 'Switch mode';

  @override
  String get modeWork => 'Work';

  @override
  String get modeWorkSubtitle => 'Get things done with DSH';

  @override
  String get modeCompanionShort => 'Companion';

  @override
  String get modeTavernSubtitle => 'Import a character card and start a story';

  @override
  String get modeStartup => 'Open on launch';

  @override
  String get nearbyThisChat => 'This chat';

  @override
  String get nearbyPermissionTitle => 'Permissions for this chat';

  @override
  String nearbyNewChatDefault(String name) {
    return 'New chats: $name';
  }

  @override
  String get nearbySetAsDefault => 'Use for new chats';

  @override
  String get nearbyManageModels => 'Manage models';

  @override
  String nearbyPermissionPill(String name) {
    return 'Permissions for this chat: $name';
  }

  @override
  String get nearbyChange => 'Change';

  @override
  String get performanceTitle => 'Performance';

  @override
  String get performanceAuto => 'Auto';

  @override
  String get performanceFull => 'Full';

  @override
  String get performanceLight => 'Light';

  @override
  String get performanceAutoHint => 'Adjust default effects for this device';

  @override
  String get performanceFullHint => 'Keep blur and animation';

  @override
  String get performanceLightHint => 'Reduce ongoing effects and resource use';

  @override
  String get performanceChoiceHint => 'Your pet and engine choices take priority';

  @override
  String get performanceCooling => 'Reducing effects until the device cools';

  @override
  String get performanceEffects => 'Interface effects';

  @override
  String get performanceBlur => 'Glass blur';

  @override
  String get performanceAnimations => 'Interface animation';

  @override
  String get performanceSystemMotion => 'Also follows the system\'s remove animations setting';

  @override
  String get performanceFluid => 'Fluid motion';

  @override
  String get performanceFluidHint =>
      'Springy releases, a soft glow under your finger, cards that open into pages. Costs almost no battery';

  @override
  String get performanceMotionDetails => 'Motion details';

  @override
  String get performanceMotionDetailsHint => 'Tune progressive blur, shimmer, and text reveal';

  @override
  String get performanceProgressiveBlur => 'Progressive edge blur';

  @override
  String get performanceProgressiveBlurHint => 'Soften content fading under top and bottom bars';

  @override
  String get performanceTextShimmer => 'Thinking text shimmer';

  @override
  String get performanceTextShimmerHint => 'Subtle sheen across thinking and active status labels';

  @override
  String get performanceTextScramble => 'Text scramble reveal';

  @override
  String get performanceTextScrambleHint => 'Decode-style character transition on status and title changes';

  @override
  String get performanceDynamicToolbar => 'Dynamic toolbar motion';

  @override
  String get performanceDynamicToolbarHint => 'Spring transitions when toolbars expand and settle';

  @override
  String get performanceFollowMode => 'Follow the performance mode';

  @override
  String get performanceRemoteHint => 'Connect to a computer or server to reduce work on this phone';

  @override
  String get performanceRefresh => 'Refresh rate';

  @override
  String get performanceRefreshMax => 'Max';

  @override
  String get performanceRefreshSystem => 'System';

  @override
  String get performanceRefreshHint =>
      'Auto: fastest while drawing, handed back when still; System: the system decides.';

  @override
  String get performanceRefreshHintOhos =>
      'Auto: fastest while things move, handed back when still; Max: always fastest, more battery and heat; System: asks for nothing extra.';

  @override
  String get performanceFrameCache => 'Frame cache';

  @override
  String get performanceFrameCacheHint => 'Smoother, with slightly more touch delay';

  @override
  String get searchKwRefreshRate => 'refresh rate high refresh 120Hz 90Hz smooth';

  @override
  String get petActionSending => 'Sending…';

  @override
  String get petActionTargetChanged => 'Host changed. Reopen Quick ask; your text is kept.';

  @override
  String get petActionSendFailed => 'Couldn’t send. Your text is kept; try again.';

  @override
  String get petActionBusy => 'This chat is busy. Choose New chat.';

  @override
  String get petActionVoiceMissing => 'Download the offline voice model in the app first.';

  @override
  String get petActionVoiceTitle => 'Voice for Quick ask';

  @override
  String get petActionVoiceReturn => 'Back to pet';

  @override
  String get petActionVoiceStop => 'Finish recording';

  @override
  String get petActionVoiceStart => 'Record';

  @override
  String get phoneDiagnosticsCollecting => 'Collecting…';

  @override
  String get phoneDiagnosticsPacking => 'Packing…';

  @override
  String get phoneDiagnosticsSharing => 'Opening share sheet…';

  @override
  String get phoneDiagnosticsSaving => 'Saving to Downloads…';

  @override
  String get phoneDiagnosticsShare => 'Share diagnostics bundle';

  @override
  String get phoneDiagnosticsShareHint => 'Attach to a bug report';

  @override
  String get phoneDiagnosticsSave => 'Save to Downloads';

  @override
  String get phoneDiagnosticsSaveHint => 'Save in Downloads/DSH-Go';

  @override
  String get phoneDiagnosticsNote =>
      'Includes versions, device info, logs and the latest crash. No API keys or tokens.';

  @override
  String get phoneDiagnosticsExport => 'Export diagnostics bundle';

  @override
  String get phoneSafeMode => 'Safe mode';

  @override
  String get phoneEngineStartingSafeEllipsis => 'Starting in Safe mode…';

  @override
  String get phoneEngineStartingEllipsis => 'Starting…';

  @override
  String get phoneEngineTidyingFilesEllipsis => 'Tidying plugin files…';

  @override
  String get phoneEngineStoppingEllipsis => 'Stopping…';

  @override
  String get phoneEngineStoppedNextSafe => 'Stopped · Next start in Safe mode';

  @override
  String get phoneEngineInstallingRuntime => 'Installing runtime…';

  @override
  String get phoneEngineRuntimeNotInstalled => 'Runtime not installed';

  @override
  String get phoneEngineErrorSeeLogs => 'Engine error. See logs for details.';

  @override
  String get phoneEngineTitle => 'Local engine';

  @override
  String get phoneEngineLocal => 'This phone’s engine';

  @override
  String get phoneEngineLogs => 'Logs';

  @override
  String get phoneEngineAutoStart => 'Start when DSH Go opens';

  @override
  String get phoneEngineKeepAlive => 'Background running';

  @override
  String get phoneEngineKeepAliveHint => 'Prevent Android from stopping the engine';

  @override
  String get phoneEngineDiagnostics => 'Diagnostics';

  @override
  String get phoneEngineDiagnosticsHint => 'Runtime info and bug reports';

  @override
  String get phoneEngineRuntime => 'Runtime';

  @override
  String get phoneEngineArchitecture => 'Architecture';

  @override
  String get phoneEngineStopTitle => 'Stop the engine?';

  @override
  String get phoneEngineStopBody => 'Active chats will be interrupted. You can start it again anytime.';

  @override
  String get phoneEngineInstallRuntime => 'Install runtime';

  @override
  String get phoneEngineStartAgain => 'Start again';

  @override
  String get phoneEngineStart => 'Start';

  @override
  String get phoneEngineRestart => 'Restart';

  @override
  String get phoneEngineResetFailed => 'Couldn’t reset';

  @override
  String get phoneEngineReset => 'Reset runtime';

  @override
  String get phoneEngineResetHint => 'Delete chats and files, then extract again';

  @override
  String get phoneEngineResetTitle => 'Reset the runtime?';

  @override
  String get phoneResetAlsoDeletes =>
      'Everything else in /root is deleted too—workspace files, AGENTS.md, and plugin data (such as memories).';

  @override
  String get phoneEngineKeepUiSkills => 'Keep interface settings and skills';

  @override
  String get phoneEngineKeepPluginsSettings => 'Keep installed plugins and settings';

  @override
  String get phoneEngineDeleteReset => 'Delete and reset';

  @override
  String get phoneEngineNotInstalled => 'Not installed';

  @override
  String get phoneEngineInstalling => 'Installing';

  @override
  String get phoneEngineStoppedSafe => 'Stopped · Safe mode';

  @override
  String get phoneEngineStartingSafe => 'Starting in Safe mode';

  @override
  String get phoneEngineStarting => 'Starting';

  @override
  String get phoneEngineTidyingFiles => 'Tidying plugin files';

  @override
  String get phoneEngineRunningProbation => 'Running · Trial';

  @override
  String get phoneEngineStartupFailed => 'Couldn’t start';

  @override
  String get phoneEngineCrashed => 'Crashed';

  @override
  String get phoneEngineKilled => 'Stopped by Android';

  @override
  String get phoneEngineError => 'Something went wrong';

  @override
  String get phoneEngineRuntimeCorrupt => 'The bundled runtime is damaged. Reinstall DSH.';

  @override
  String get phoneEngineExited => 'The engine quit unexpectedly';

  @override
  String get phoneEngineRuntimeMissing => 'The runtime isn’t installed yet';

  @override
  String get phoneEngineSafeUnsupported => 'This runtime doesn’t support Safe mode. Update DSH.';

  @override
  String get phoneEngineRuntimeIncomplete => 'The bundled runtime is incomplete. Reinstall DSH.';

  @override
  String get phoneLogEmpty => 'No logs yet';

  @override
  String get phoneLogShareTitle => 'DSH engine logs';

  @override
  String get phoneLogCopyAll => 'Copy all';

  @override
  String get phoneBackgroundAllow => 'Allow access';

  @override
  String get phoneToolScreen => 'Read screen';

  @override
  String get phoneToolCollect => 'Scroll and collect';

  @override
  String get phoneToolTap => 'Tap';

  @override
  String get phoneToolType => 'Type';

  @override
  String get phoneToolScroll => 'Swipe';

  @override
  String get phoneToolKey => 'Press key';

  @override
  String get phoneToolTapCoordinates => 'Tap coordinates';

  @override
  String get phoneToolHandoff => 'Hand back to you';

  @override
  String get phoneToolOpenApp => 'Open app';

  @override
  String get phoneToolListApps => 'View apps';

  @override
  String get phoneToolIntent => 'System action';

  @override
  String get phoneToolNotify => 'Send notification';

  @override
  String get phoneToolClipboard => 'Clipboard';

  @override
  String get phoneToolAction => 'Action';

  @override
  String get phoneDecisionContinued => 'You continued';

  @override
  String get phoneDecisionDone => 'Executed';

  @override
  String get phoneDecisionAllowed => 'You allowed it';

  @override
  String get phoneDecisionPauseExpired => 'Paused too long';

  @override
  String get phoneDecisionBlocked => 'Blocked';

  @override
  String get phoneDecisionTimeout => 'Timed out';

  @override
  String get phoneDecisionUnavailable => 'Unavailable';

  @override
  String get phoneDecisionScreenChanged => 'Screen changed';

  @override
  String get phoneDecisionFailed => 'Didn’t work';

  @override
  String get phoneActionLogTitle => 'Action log';

  @override
  String get phoneActionLogSubtitle => 'Records actions, never screen contents';

  @override
  String get phoneActionLogRefresh => 'Refresh';

  @override
  String get phoneActionLogEmpty => 'No actions yet';

  @override
  String get phoneActionLogEmptyHint => 'Every step DSH takes on your phone appears here';

  @override
  String get phoneAppRuleDeny => 'Hands off';

  @override
  String get phoneAppRuleConfirm => 'Every step';

  @override
  String get phoneAppRuleNormal => 'As usual';

  @override
  String get phoneAppRuleDenyHint => 'No reading or tapping. Default for banking and payment apps.';

  @override
  String get phoneAppRuleConfirmHint => 'Can read. Asks before tapping or typing.';

  @override
  String get phoneAppRuleNormalHint => 'Asks only before sensitive actions, like sending';

  @override
  String get phoneAppRulesTitle => 'App rules';

  @override
  String get phoneAppRulesSubtitle => 'Unlisted apps work as usual. Sensitive actions still need approval.';

  @override
  String get phoneAppRulesUnavailable => 'Can’t read app rules';

  @override
  String get phoneTryLater => 'Try again later';

  @override
  String get phoneAppRulesChanged => 'As usual · Changed by you';

  @override
  String get phoneAppRulesAdd => 'Add app';

  @override
  String get phoneAppRulesAddHint => 'Add by package name';

  @override
  String get phoneSensitiveActionsNote => 'Passwords, verification codes, payments and system settings are up to you';

  @override
  String get phoneAppRulesSaveFailed => 'Couldn’t save. Try again later.';

  @override
  String get phoneAppRulesAcceptRisk => 'Change anyway';

  @override
  String get phoneAppRulesPackage => 'Package name';

  @override
  String get phoneAppRulesPackageHint => 'Find it in Settings → Apps → App info';

  @override
  String get phoneAlwaysAllowTitle => 'Always allow';

  @override
  String get phoneAlwaysAllowOff => 'Off';

  @override
  String phoneAlwaysAllowCount(int count) {
    return '$count apps allowed';
  }

  @override
  String get phoneAlwaysAllowSwitchHint => 'Send content to the apps you pick without asking';

  @override
  String get phoneAlwaysAllowWarning =>
      'Once on, DSH sends content to these apps without asking—and sent items can’t be undone.';

  @override
  String get phoneAlwaysAllowConfirm => 'Turn on';

  @override
  String get phoneAlwaysAllowAdd => 'Add app';

  @override
  String get phoneAlwaysAllowEmpty => 'No apps allowed yet';

  @override
  String get phoneAlwaysAllowRemove => 'Remove';

  @override
  String get phoneAlwaysAllowSaveFailed => 'Couldn’t save';

  @override
  String get phoneDndRequiresAndroid => 'Requires Android 14 or later';

  @override
  String get phoneDndHiddenScreen => 'Works on a hidden screen';

  @override
  String get phoneNotReadyYet => 'Not ready yet';

  @override
  String get phoneActionFailedLater => 'Couldn’t complete. Try again later.';

  @override
  String get phoneDndDisabled => 'Non-disruptive mode is off';

  @override
  String get phoneDndEnabled => 'Non-disruptive mode is on';

  @override
  String get phoneDndShizukuPermissionFailed => 'Not authorized. Allow DSH Go in Shizuku’s “Application management”.';

  @override
  String get phoneDndPairedConnect => 'Paired. Tap “Connect”.';

  @override
  String get phoneDndTitle => 'Non-disruptive mode';

  @override
  String get phoneDndSubtitle => 'Works on a hidden screen while you use your phone';

  @override
  String get phoneDndUnsupported => 'This phone needs Android 14 or later to use this feature.';

  @override
  String get phoneDndRequirements => 'Requirements';

  @override
  String get phoneDndKeepUnlocked => 'Keep the screen on and unlocked.';

  @override
  String get phoneDndReactivate => 'Reactivate after restarting your phone.';

  @override
  String get phoneDndKeepDebugging => 'With Shizuku or Direct ADB, stay on Wi-Fi with Wireless debugging on.';

  @override
  String get phoneReady => 'Ready';

  @override
  String get phoneDndDirectAdb => 'Direct ADB';

  @override
  String get phoneDndChannels => 'Connection';

  @override
  String get phoneDndShizukuFor => 'Phones with the Shizuku app';

  @override
  String get phoneDndSuiFor => 'Sui module on Magisk or KernelSU';

  @override
  String get phoneDndRootFor => 'Rooted phones';

  @override
  String get phoneDndAdbFor => 'No extra app, uses wireless debugging';

  @override
  String get phoneDndStateInUse => 'In use';

  @override
  String get phoneDndStateNotReady => 'Not ready';

  @override
  String get phoneDndStateUsable => 'Ready';

  @override
  String get phoneDndStateNeedsGrant => 'Needs permission';

  @override
  String get phoneDndStateNotRunning => 'Not running';

  @override
  String get phoneDndStateNotInstalled => 'Not installed';

  @override
  String get phoneDndStateNotFound => 'Not found';

  @override
  String get phoneDndStateViaSui => 'Via Sui';

  @override
  String get phoneDndStateWaiting => 'Waiting';

  @override
  String get phoneDndStateDisconnected => 'Not connected';

  @override
  String get phoneDndStateNotPaired => 'Not paired';

  @override
  String get phoneDndShizukuViaSui => 'On this phone the Shizuku interface comes from Sui. Use Sui instead.';

  @override
  String get phoneDndSuiMissing =>
      'Sui not detected. Install the Sui module in Magisk or KernelSU, reboot, and come back.';

  @override
  String get phoneDndSuiRunning => 'Sui interface available';

  @override
  String get phoneDndSuiStopped =>
      'Sui interface unavailable. Check that the Sui module is enabled, reboot, and retry.';

  @override
  String get phoneDndSuiAllSet => 'Sui is running and authorized. Connect the background screen next.';

  @override
  String get phoneDndSuiPermissionFailed =>
      'Couldn’t ask Sui for permission. Check that the Sui module is enabled and try again.';

  @override
  String get phoneDndRootWaiting => 'Waiting for root. Answer your root manager’s prompt.';

  @override
  String get phoneDndRootConnected =>
      'Root connected. If it drops, select it here again—or enable “Keep root channel” under More settings for automatic re-requests.';

  @override
  String get phoneDndRootConnectedKept => 'Root connected. If it drops, DSH Go requests it again automatically.';

  @override
  String get phoneDndRootRetry => 'Ask for root again';

  @override
  String get phoneDndInstallShizuku => 'Install Shizuku first (free and open source).';

  @override
  String get phoneDndOpenShizukuSite => 'Open Shizuku website';

  @override
  String get phoneDndStartShizuku =>
      'Open Shizuku on Wi-Fi and follow “Start via Wireless debugging”. This page refreshes when you return.';

  @override
  String get phoneDndGrantShizukuHint => 'Shizuku is running. Allow DSH Go to use it next.';

  @override
  String get phoneDndGrantShizuku => 'Allow DSH Go';

  @override
  String get phoneDndShizukuAllSet => 'Shizuku is running and authorized. Connect the background screen next.';

  @override
  String get phoneDndShizukuInstalled => 'Shizuku installed';

  @override
  String get phoneDndShizukuRunning => 'Shizuku running';

  @override
  String get phoneDndShizukuGranted => 'DSH Go allowed';

  @override
  String get phoneDndShizukuCompatibility =>
      'This Android version has compatibility issues with the official Shizuku release.';

  @override
  String get phoneDndWirelessDebuggingOn => 'Wireless debugging on';

  @override
  String get phoneDndPaired => 'Paired';

  @override
  String get phoneDndConnected => 'Connected';

  @override
  String get phoneDndDeveloperOptionsStep =>
      'Enable Developer options: tap “Build number” 7 times in “About phone”.\n\nOn Xiaomi, tap “OS version” in “My device → Detailed info and specs”; on vivo, tap “Software version”.';

  @override
  String get phoneDndWirelessDebuggingStep =>
      'On Wi-Fi, turn on “Wireless debugging” in Developer options (usually under “System” or “Additional settings”).';

  @override
  String get phoneDndStartPairingStep => 'Return here and tap “Start pairing”. DSH sends a notification.';

  @override
  String get phoneDndGetPairingCodeStep =>
      'In “Wireless debugging”, tap “Pair device with pairing code” to get the 6-digit code.';

  @override
  String get phoneDndEnterPairingCodeStep => 'Enter the code in DSH’s notification, then tap “Connect” once paired.';

  @override
  String get phoneDndStartPairing => 'Start pairing';

  @override
  String get phoneDndPairingNotificationSent => 'Notification sent. Get the code in “Wireless debugging”.';

  @override
  String get phoneDndManualEntry => 'Enter manually';

  @override
  String get phoneDndConnect => 'Connect';

  @override
  String get phoneDndManualEntryHint => 'No input field in the notification? Use “Enter manually”.';

  @override
  String get phoneDndXiaomiUsbHint =>
      'Turning on “USB debugging (Security settings)” requires a SIM card and a Xiaomi account.';

  @override
  String get phoneDndEnterCodeTitle => 'Enter pairing code';

  @override
  String get phoneDndCodeLabel => '6-digit pairing code';

  @override
  String get phoneDndPortLabel => 'Port (optional)';

  @override
  String get phoneDndPortHint => 'The number after the colon in “IP address & port” below the pairing code';

  @override
  String get phoneDndPair => 'Pair';

  @override
  String get phoneConfirmAsk => 'Always ask';

  @override
  String get phoneConfirmTask => 'This task';

  @override
  String get phoneConfirmAlways => 'Always skip';

  @override
  String get phoneConfirmAskHint => 'Asks before entering a new app, sending, deleting or paying';

  @override
  String get phoneConfirmTaskHint => 'Asks once this round';

  @override
  String get phoneConfirmAlwaysHint => 'Acts without asking';

  @override
  String get phoneConfirmTitle => 'Confirmation';

  @override
  String get phoneConfirmAlwaysTitle => 'Always skip confirmation?';

  @override
  String get phoneConfirmAlwaysBody => 'Opening apps, tapping, sending and deleting will happen without asking you.';

  @override
  String get phoneConfirmSaveFailed => 'Couldn’t change. Try again later.';

  @override
  String get phoneEnableFailed => 'Couldn’t turn on. Try again later.';

  @override
  String get phoneDisableFailed => 'Couldn’t turn off. Try again later.';

  @override
  String get phoneEnabled => 'On';

  @override
  String get phoneDisabled => 'Off';

  @override
  String get phoneOpenAccessibilityFailed => 'Can’t open settings. Find DSH in Settings → Accessibility.';

  @override
  String get phoneOpenAppInfoFailed => 'Can’t open app info. Find DSH Go in Settings → Apps.';

  @override
  String get phoneStopFailed => 'Couldn’t stop. Tap “Stop” on the floating bar or notification.';

  @override
  String get phoneControlTitle => 'Phone control';

  @override
  String get phoneControlSubtitle => 'Reads the screen and taps for you. Stop anytime.';

  @override
  String get phoneControlWorking => 'Operating your phone';

  @override
  String get phoneControlTaskNoConfirmHint =>
      'Confirmation skipped for this task · Pause or stop from the floating bar';

  @override
  String get phoneControlFloatingBarHint => 'Pause or stop from the floating bar';

  @override
  String get phoneControlAdvanced => 'More settings';

  @override
  String get phoneDndMoreChannels => 'More connections (Root / Sui)';

  @override
  String get phoneDndChangeChannel => 'Change connection';

  @override
  String get phoneDndPairingHelp => 'Pairing help / manual entry';

  @override
  String get phoneDndConnectHelp => 'Cannot connect?';

  @override
  String get phoneDndPairNext =>
      'Turn on “Wireless debugging” in Developer options, tap “Start pairing”, then enter the code in the notification.';

  @override
  String get phoneControlKeepAliveHint => 'Prevent Android from turning off accessibility';

  @override
  String get phoneControlReadingEllipsis => 'Reading…';

  @override
  String get phoneControlNotReady => 'Not ready';

  @override
  String get phoneControlNotEnabled => 'Off';

  @override
  String get phoneControlSafeModeNotLoaded => 'Not loaded in Safe mode';

  @override
  String get phoneControlLocalOnly => 'Only available with this phone’s engine';

  @override
  String get phoneControlAfterEngineStarts => 'Takes effect when the engine starts';

  @override
  String get phoneControlNeedsAccessibility => 'One step left: turn on accessibility';

  @override
  String get phoneControlReady => 'Ready to control your phone';

  @override
  String get phoneControlSetup => 'Setup';

  @override
  String get phoneControlAccessibilityService => 'Accessibility service';

  @override
  String get phoneControlAccessibilityReady => 'Ready to read the screen and tap';

  @override
  String get phoneControlAccessibilityReconnect => 'Service disconnected. Turn it off and on again.';

  @override
  String get phoneControlAccessibilityHint => 'Needed to read the screen and tap';

  @override
  String get phoneControlGoSettings => 'Open settings';

  @override
  String get phoneControlGoEnable => 'Turn on';

  @override
  String get phoneControlAccessibilityBlocked => 'Accessibility switch disabled?';

  @override
  String get phoneControlRestrictedAfterAttempt =>
      'Looks like it didn’t turn on. Sideloaded apps need “Allow restricted settings” first.';

  @override
  String get phoneControlRestrictedHint => 'Sideloaded apps need “Allow restricted settings” first';

  @override
  String get phoneControlNotifications => 'Notifications';

  @override
  String get phoneControlNotificationsPairingHint => 'Used for approvals, stopping and pairing codes';

  @override
  String get phoneControlNotificationsHint => 'Needed for approvals and the “Stop” button';

  @override
  String get phoneControlAllowed => 'Allowed';

  @override
  String get phoneControlTry => 'Try it';

  @override
  String get phoneControlReadScreen => 'Read current screen';

  @override
  String get phoneControlReadScreenHint => 'See what DSH reads, without sending it to the model';

  @override
  String get phoneControlEnableAccessibilityFirst => 'Turn on the accessibility service first';

  @override
  String get phoneControlLoading => 'Loading';

  @override
  String get phoneControlRules => 'Rules';

  @override
  String get phoneControlRecentActions => 'Recent actions';

  @override
  String get phoneControlRecentActionsHint => 'Every step is logged, without screen contents';

  @override
  String get phoneControlAllActions => 'All actions';

  @override
  String get phoneControlModuleNotReady => 'Phone control isn’t ready in this version';

  @override
  String get phoneControlSafeModeUnavailable => 'Unavailable in Safe mode';

  @override
  String get phoneControlSafeModeHint => 'Safe mode skips plugins. Switch to normal mode to use this.';

  @override
  String get phoneControlRemoteHost => 'Connected to a remote host';

  @override
  String get phoneControlCapabilities => 'What you can do';

  @override
  String get phoneControlIntents => 'Alarms, events, maps, sharing';

  @override
  String get phoneControlNoExtraPermissions => 'No extra permissions needed';

  @override
  String get phoneControlReadToTable => 'Read the screen into tables or tasks';

  @override
  String get phoneControlNeedsAccessibilityHint => 'Requires accessibility';

  @override
  String get phoneControlTapType => 'Tap and type for you';

  @override
  String get phoneControlSensitiveHint => 'Asks before sending or buying. Never pays.';

  @override
  String get phoneDisclosureWhatTitle => 'What it reads';

  @override
  String get phoneDisclosureWhatBody => 'Text on screen—plus a screenshot when using a vision model.';

  @override
  String get phoneDisclosureWhenTitle => 'When it reads';

  @override
  String get phoneDisclosureWhenBody =>
      'Only when you run a task or tap “Read current screen”—never in the background.';

  @override
  String get phoneDisclosureWhoTitle => 'Who receives it';

  @override
  String get phoneDisclosureWhoBody =>
      'Sent to your chosen cloud DeepSeek model; bank card and ID numbers are masked first.';

  @override
  String get phoneDisclosureNeverTitle => 'What it won’t do by default';

  @override
  String get phoneDisclosureNeverBody =>
      'Never enters passwords/codes or changes system settings (hands back to you instead), and stays out of banking and payment apps.';

  @override
  String get phoneDisclosureStopTitle => 'Stop anytime';

  @override
  String get phoneDisclosureStopBody =>
      'Use the floating bar anytime to pause, stop, or steer. Keep your phone unlocked and screen on.';

  @override
  String get phoneDisclosureTitle => 'Before turning on Phone control';

  @override
  String get phoneDisclosureIntro =>
      'DSH reads your screen and taps for you to get tasks done. Here’s what to know first:';

  @override
  String get phoneDisclosureRestartNote => 'The engine will restart, interrupting any reply in progress';

  @override
  String get phoneDisclosureNotNow => 'Not now';

  @override
  String get phoneDisclosureAgreeEnable => 'Agree';

  @override
  String get phoneCheckUnknown => 'Not sure';

  @override
  String get phoneCheckYes => 'Yes';

  @override
  String get phoneCheckNotYet => 'Not yet';

  @override
  String get phoneRomStock => 'Stock / Other';

  @override
  String get phoneRestrictedAccessibility => 'Accessibility';

  @override
  String get phoneRestrictedOpenAccessibility => 'Turn on accessibility';

  @override
  String get phoneRestrictedOverlay => 'Floating window';

  @override
  String get phoneRestrictedOpenOverlay => 'Turn on floating window';

  @override
  String get phoneRestrictedTryAccessibility =>
      'First tap DSH in “Accessibility”, then tap “OK” on the “Restricted setting” alert so the option below appears.';

  @override
  String get phoneRestrictedOpenInfoStep => 'Return here and tap “Open app info”.';

  @override
  String get phoneRestrictedBackAccessibility => 'Return to “Accessibility” and turn on DSH.';

  @override
  String get phoneRestrictedMenuStep =>
      'Tap the three dots at the top right, choose “Allow restricted settings”, and verify your screen lock.';

  @override
  String get phoneRestrictedTryOverlay =>
      'First tap DSH Go in floating window settings, then tap “OK” on the “Restricted setting” alert so the option below appears.';

  @override
  String get phoneRestrictedBackOverlay => 'Return to floating window settings and turn on DSH Go.';

  @override
  String get phoneRestrictedHuaweiOverlay =>
      'HarmonyOS 4 and earlier usually skip this—just enable DSH Go in floating window settings.';

  @override
  String get phoneRestrictedHuaweiAccessibility =>
      'HarmonyOS 4 and earlier usually skip this—just enable DSH in “Accessibility”.';

  @override
  String get phoneRestrictedVivoNote =>
      'Location varies by OriginOS version—if there are no three dots, scroll to the bottom of App info.';

  @override
  String get phoneRestrictedAdvancedStep => 'In “Advanced settings”, find “Allow restricted settings” and turn it on.';

  @override
  String get phoneRestrictedOppoNote =>
      'If ColorOS hides this option, reinstall the DSH APK over the existing app via the built-in Files app (no uninstall needed; data stays), then enable Accessibility.';

  @override
  String get phoneRestrictedHuaweiNote =>
      'If “Restricted setting” appears in Accessibility, follow the “Stock / Other” steps.';

  @override
  String get phoneRestrictedTitle => 'Allow restricted settings';

  @override
  String get phoneRestrictedSteps => 'Steps';

  @override
  String get phoneRestrictedDiagram => 'Illustration';

  @override
  String get phoneRestrictedOpenInfo => 'Open app info';

  @override
  String get phoneRestrictedOpenOverlayFailed =>
      'Can’t open floating window settings. Search for “Floating window” in Settings.';

  @override
  String get phoneRestrictedOpenAccessibilityFailed =>
      'Can’t open accessibility settings. Search for “Accessibility” in Settings.';

  @override
  String get phoneRestrictedFootnote =>
      'Labels vary by phone—search Settings for “Restricted”, or restart your phone if it still won’t enable.';

  @override
  String get phoneRestrictedAppInfo => 'App info';

  @override
  String get phoneRestrictedPermissionsManager => 'Permission manager';

  @override
  String get phoneRestrictedBatterySaver => 'Battery saver';

  @override
  String get phoneRestrictedAdvanced => 'Advanced settings';

  @override
  String get phoneRestrictedPermissions => 'Permissions';

  @override
  String get phoneRestrictedBattery => 'Battery';

  @override
  String get phoneRestrictedDiagramAdvanced =>
      'Illustration: In App info, tap “Advanced settings”, then turn on “Allow restricted settings”.';

  @override
  String get phoneRestrictedDiagramMenu =>
      'Illustration: In App info, tap the three dots at the top right, then choose “Allow restricted settings”.';

  @override
  String get phoneRestrictedCaptionAdvanced => '① Tap “Advanced settings”';

  @override
  String get phoneRestrictedCaptionMenu => '① Tap the three dots';

  @override
  String get phoneRestrictedCaptionToggle => '② Turn on this switch';

  @override
  String get phoneRestrictedCaptionOption => '② Choose this option';

  @override
  String get phoneScreenReadFailed => 'Couldn’t read the screen';

  @override
  String get phoneScreenUnknownReason => 'Unknown reason';

  @override
  String get phoneScreenReadFailedHint =>
      'Check that accessibility is on. Android blocks reading password and payment screens.';

  @override
  String get phoneScreenCurrent => 'Current screen';

  @override
  String get phoneScreenEmpty => '(No readable text on screen)';

  @override
  String get phoneScreenReadNote => 'This is what the model would see. This read wasn’t sent to the model.';

  @override
  String get phoneFailureSafeStartup => 'Couldn’t start even in Safe mode';

  @override
  String get phoneFailureSafeStartupHint => 'Likely a global configuration or runtime issue';

  @override
  String get phoneFailureKilled => 'Android stopped the engine';

  @override
  String get phoneFailureKilledHint => 'Likely low memory or battery restrictions';

  @override
  String get phoneFailureLaunch => 'Local runtime couldn’t start';

  @override
  String get phoneFailureLaunchHint => 'Check the logs, or connect to a remote host to continue';

  @override
  String get phoneFailureTawcHint =>
      'PRoot couldn’t start the local engine. Try launching with tawcroot—your existing runtime and data stay intact.';

  @override
  String get phoneFailureRetryWithTawcroot => 'Start with tawcroot';

  @override
  String get phoneFailureNoSpaceHint => 'Free up some space and try again';

  @override
  String get phoneFailureStartup => 'DSH couldn’t start';

  @override
  String get phoneFailureCrashedEarly => 'DSH crashed soon after starting';

  @override
  String get phoneFailureCrashedLate => 'DSH crashed while running';

  @override
  String get phoneFailureFatal => 'The engine reported a fatal error';

  @override
  String get phoneFailureRestore => 'Restore configuration';

  @override
  String get phoneFailureDisableThirdParty => 'Disable third-party plugins';

  @override
  String get phoneFailureEnterSafe => 'Enter Safe mode';

  @override
  String get phoneFailureStartNormal => 'Start normally';

  @override
  String get phoneFailureGlobalPatch => 'Global patch';

  @override
  String get phoneFailureEnvironment => 'Environment variables';

  @override
  String get phoneSafeMoveAsideTitle => 'Move these files aside first?';

  @override
  String get phoneSafeMoveAsideIntro => 'They affect all configurations, including Safe mode:';

  @override
  String get phoneSafeMoveAsideNote =>
      'Files are only renamed (with .off-timestamp), never deleted—you can rename them back later.';

  @override
  String get phoneSafeStartDirectly => 'Start directly';

  @override
  String get phoneSafeMoveAsideStart => 'Move and start';

  @override
  String get phoneSafeNoRestoreNeeded => 'Configuration matches the last working version. No restore needed.';

  @override
  String get phoneSafeNoRestoreRecord => 'No previous working configuration recorded';

  @override
  String get phoneSafeRestoreTitle => 'Restore the last working configuration?';

  @override
  String get phoneSafeRestoreStart => 'Restore and start';

  @override
  String get phoneSafeRestoredStarting => 'Restored the last working configuration. Starting…';

  @override
  String get phoneSafeRestoreFailed => 'Couldn’t restore';

  @override
  String get phoneSafeStopIncomplete =>
      'Couldn’t confirm the engine stopped, so settings weren’t changed. Check the logs and retry.';

  @override
  String get phoneSafeRestartIncomplete =>
      'Configuration updated, but the engine hasn’t stopped yet. Wait for it to stop, then start it again.';

  @override
  String get phoneSafeRestoreIntro => 'DSH will restore the last working configuration:';

  @override
  String get phoneSafeRestoreSettings => '• Restore settings to that version (save current settings as a backup)';

  @override
  String get phoneSafeRestoreNote =>
      'No plugins are uninstalled and no internet is needed. Re-enable disabled plugins anytime.';

  @override
  String get phoneSafeDisableThirdPartyTitle => 'Disable third-party plugins and restart normally?';

  @override
  String get phoneSafeDisableThirdPartyStart => 'Disable and restart';

  @override
  String get phoneSafeDisableThirdPartyNone => 'No third-party plugins are currently enabled';

  @override
  String get phoneSafeDisableThirdPartyIntro =>
      'These third-party plugins will be disabled before restarting in normal mode:';

  @override
  String get phoneSafeDisableThirdPartyNote =>
      'No plugins are uninstalled and your chats and settings stay intact. Re-enable them anytime in Plugin Manager.';

  @override
  String get phoneSafeDisableThirdPartyStarting => 'Third-party plugins disabled. Starting normally…';

  @override
  String get phoneSafeDisableThirdPartyReopening => 'Third-party plugins disabled. Reopening the app to apply…';

  @override
  String get phoneSafeDisableThirdPartyFailed => 'Couldn’t disable third-party plugins';

  @override
  String get phoneSafeDisableThirdPartySettings => 'Disable third-party plugins and restart';

  @override
  String get phoneSafeLeaveTitle => 'Return to normal mode?';

  @override
  String get phoneSafeLeaveBody =>
      'Starts with your original config and plugins. Web settings changed in Safe mode won’t be kept.';

  @override
  String get phoneSafeLeave => 'Return to normal mode';

  @override
  String get phoneSafeMovePatch => 'Move patch aside';

  @override
  String get phoneSafeMoveFiles => 'Move files aside';

  @override
  String get phoneSafeFailureLog => 'Logs around the failure';

  @override
  String get phoneSafeFailureLogEmpty => 'No output recorded at the time of failure';

  @override
  String get phoneSafeBannerTitle => 'Safe mode · Plugins not loaded';

  @override
  String get phoneSafeBannerProbation => 'Trying normal mode';

  @override
  String get phoneSafeBannerProbationHint =>
      'If no errors occur within 2 minutes, recovery is complete. Otherwise, Safe mode returns automatically.';

  @override
  String get phoneSafeBannerRunningHint => 'Your chats are safe. Fix the configuration, then return to normal mode.';

  @override
  String get phoneSafeBannerFailedHint => 'Couldn’t start even in Safe mode. Check the engine page.';

  @override
  String get phoneSafeBannerStoppedHint => 'Engine stopped. Next start will still use Safe mode.';

  @override
  String get phoneSafeRepair => 'Help me fix it';

  @override
  String get phoneSafeReasonStartup => 'Failed to start twice in a row';

  @override
  String get phoneSafeReasonProbation => 'Crashed again after recovery';

  @override
  String get phoneSafeReasonManual => 'Turned on manually';

  @override
  String get phoneSafeNormalSettingsHint => 'Restart with original configuration and plugins';

  @override
  String get phoneSafeStartSettings => 'Start in Safe mode';

  @override
  String get phoneSafeStartSettingsHint => 'Skip plugins to troubleshoot startup';

  @override
  String get phoneSafeAutoSettings => 'Automatic Safe mode';

  @override
  String get phoneSafeAutoSettingsHint => 'Turn on after repeated startup failures';

  @override
  String get phoneAccentMist => 'Mist';

  @override
  String get phoneAccentDaiqing => 'Teal';

  @override
  String get phoneAccentDusk => 'Dusk';

  @override
  String get phoneAccentTurquoise => 'Aqua';

  @override
  String get phoneAccentAmber => 'Amber';

  @override
  String get phoneAccentGraphite => 'Slate';

  @override
  String get phoneAccentCustom => 'Custom';

  @override
  String phoneEngineInstallPercent(int percent) {
    return 'Installing · $percent%';
  }

  @override
  String phoneEngineStatusSemantics(String prefix, String status) {
    return '$prefix engine: $status';
  }

  @override
  String phoneLogLineCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count lines', one: '1 line');
    return '$_temp0';
  }

  @override
  String phoneSafeDisableThirdPartySettingsHint(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Disable $count enabled third-party plugins and restart normally without uninstalling or deleting chats',
      one: 'Disable 1 enabled third-party plugin and restart normally without uninstalling or deleting chats',
    );
    return '$_temp0';
  }

  @override
  String phoneLogCopiedLines(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Copied $count lines',
      one: 'Copied 1 line',
    );
    return '$_temp0';
  }

  @override
  String phoneAppRuleDefault(String rule) {
    return 'Default: $rule';
  }

  @override
  String phoneAppRulesLoosenTitle(String app) {
    return 'Let DSH operate “$app”?';
  }

  @override
  String phoneAppRulesSkipStepsTitle(String app) {
    return 'Stop confirming each step in “$app”?';
  }

  @override
  String phoneDndBrowserFailed(String url) {
    return 'Can’t open the browser. URL: $url';
  }

  @override
  String phoneDndChannelReady(String channel) {
    return '$channel · Ready';
  }

  @override
  String phoneDndChannelStatus(String channel, String reason) {
    return '$channel · $reason';
  }

  @override
  String phoneDndUsing(String channel) {
    return 'Using $channel';
  }

  @override
  String phoneDndEnableWith(String mode) {
    String _temp0 = intl.Intl.selectLogic(mode, {
      'shizuku': 'Turn on with Shizuku',
      'sui': 'Turn on with Sui',
      'root': 'Turn on with Root',
      'adb': 'Turn on with Direct ADB',
      'other': 'Turn on',
    });
    return '$_temp0';
  }

  @override
  String phoneDndSwitchTo(String mode) {
    String _temp0 = intl.Intl.selectLogic(mode, {
      'shizuku': 'Switch to Shizuku',
      'sui': 'Switch to Sui',
      'root': 'Switch to Root',
      'adb': 'Switch to Direct ADB',
      'other': 'Switch to this channel',
    });
    return '$_temp0';
  }

  @override
  String phoneControlWorkingApp(String app) {
    return 'Operating “$app”';
  }

  @override
  String phoneControlPolicySummary(int denied, int confirmed) {
    String _temp0 = intl.Intl.pluralLogic(
      denied,
      locale: localeName,
      other: '$denied apps off limits',
      one: '1 app off limits',
    );
    String _temp1 = intl.Intl.pluralLogic(
      confirmed,
      locale: localeName,
      other: '$confirmed apps confirm each step',
      one: '1 app confirms each step',
    );
    return '$_temp0 · $_temp1';
  }

  @override
  String phoneControlRemoteHint(String host) {
    return 'DSH on “$host” can’t control this phone. Switch to “This phone” to use it.';
  }

  @override
  String phoneRestrictedSubtitle(String place) {
    return 'Allow this for sideloaded apps to enable the $place switch';
  }

  @override
  String phoneRestrictedDone(String place) {
    return '$place is on. You can go back.';
  }

  @override
  String phoneFailurePlugins(String plugins) {
    return 'May be related to plugins “$plugins”';
  }

  @override
  String phoneFailureRequired(String components) {
    return 'Required components $components failed startup checks';
  }

  @override
  String phoneSafeRestoreAt(String when) {
    return 'DSH will restore the working configuration from $when:';
  }

  @override
  String phoneSafeRestoreDisable(String plugins) {
    return '• Disable: $plugins';
  }

  @override
  String phoneSafeRestoreChanged(String plugins) {
    return '  ($plugins updated since then; can only be disabled for now)';
  }

  @override
  String phoneSafeRestoreEnable(String plugins) {
    return '• Re-enable: $plugins';
  }

  @override
  String phoneSafeTodayTime(String time) {
    return 'Today $time';
  }

  @override
  String phoneSafeReasonPlugins(String plugins) {
    return 'Failed to start twice in a row. Suspected plugins: $plugins';
  }

  @override
  String get phoneListSeparator => ', ';

  @override
  String get phonePluginQuoteSeparator => '”, “';

  @override
  String phoneEngineRunningAt(String address) {
    return 'Running · $address';
  }

  @override
  String phoneEngineSafeAt(String address) {
    return 'Safe mode · $address';
  }

  @override
  String get phoneAppRulesLoosenBody =>
      'Banking and payment apps may detect automation and restrict or freeze accounts. By default, DSH never enters passwords or pays.';

  @override
  String get phoneAppRulesSkipStepsBody =>
      'Apps like WeChat monitor for automation and may force-log out accounts.\n\nUnder “As usual”, only sensitive actions like sending messages still ask first.';

  @override
  String get phoneResetDeletesChatsWorkspaces => 'chats and workspaces';

  @override
  String get phoneResetBodyChatsWorkspaces => 'This will delete chats and workspaces, then reinstall the runtime.';

  @override
  String get phoneResetDeletesWithPlugins => 'chats, workspaces, plugins and settings';

  @override
  String get phoneResetBodyWithPlugins =>
      'This will delete chats, workspaces, plugins and settings, then reinstall the runtime.';

  @override
  String get phoneResetDeletesWithUi => 'chats, workspaces, interface settings and skills';

  @override
  String get phoneResetBodyWithUi =>
      'This will delete chats, workspaces, interface settings and skills, then reinstall the runtime.';

  @override
  String get phoneResetDeletesEverything => 'chats, workspaces, plugins, settings, interface settings and skills';

  @override
  String get phoneResetBodyEverything =>
      'This will delete chats, workspaces, plugins, settings, interface settings and skills, then reinstall the runtime.';

  @override
  String phoneEngineStorageDetails(String needed, String free) {
    return 'Not enough storage: about $needed MB needed, $free MB available';
  }

  @override
  String get phoneControlEnabledRestarting => 'On · Restarting the engine';

  @override
  String get phoneControlDisabledRestarting => 'Off · Restarting the engine';

  @override
  String get phoneControlEnabledPending => 'On · Takes effect when the engine starts';

  @override
  String get phoneReturnAfterDone => 'Back to DSH Go when done';

  @override
  String get phoneReturnAfterDoneHint => 'Closes the bar, opens the chat';

  @override
  String get phoneFloatingBar => 'Floating bar';

  @override
  String get phoneIdleOpacity => 'Idle opacity';

  @override
  String get phoneAutoCollapse => 'Collapse when idle';

  @override
  String get phoneAutoCollapseHint => 'Shrinks to a floating dot when idle; when off, collapses only when tapped';

  @override
  String get phoneEdgeGlow => 'Screen edge glow';

  @override
  String get phoneEdgeGlowHint => 'Light round the screen while DSH works';

  @override
  String get phoneSystemIsland => 'Show in the system island';

  @override
  String get phoneSystemIslandHint =>
      'Uses the system island or status-bar chip instead of the floating bar on Android 16 Live Updates and HyperOS Focus devices (Xiaomi, OPPO/OnePlus/realme, Honor, Pixel, Samsung, etc.)';

  @override
  String get phoneSystemIslandOff =>
      'Enable “Live activity” in notification settings first; falls back to the floating bar until then';

  @override
  String get phoneSystemIslandUnsupported => 'This phone has no system island to use; the floating bar shows';

  @override
  String get phoneDeveloperOptions => 'Developer options';

  @override
  String get phoneDirectEngine => 'Direct local engine launch';

  @override
  String get phoneDirectHint =>
      'Experimental and off by default; applies on next start.\n\nSome phones (e.g. Android 16) block direct launch and fall back to compatible launch automatically. Your data stays safe.';

  @override
  String get phoneDirectFailedHint =>
      'Direct launch failed, so compatible launch is in use. Stop the engine and re-enable to try again.';

  @override
  String get phoneDirectCompatibleHint =>
      'Used compatible launch this time (see reason above). Your setting is kept for the next start.';

  @override
  String get phoneDirectStopFirst => 'Stop the local engine before changing its launch method.';

  @override
  String get phoneDirectSafeHint =>
      'Safe mode uses compatible launch. This choice applies when you return to normal mode.';

  @override
  String get phoneDirectNeedsRuntime => 'This option needs a runtime with direct launch support.';

  @override
  String get phoneDirectChangeFailed => 'Could not change the launch method. Stop the local engine and try again.';

  @override
  String get phoneTawcEngine => 'tawcroot fast launch';

  @override
  String get phoneTawcHint =>
      'On by default; applies on next start (mutually exclusive with Direct launch). Starts ~3× faster and speeds up package installs and apt, falling back to compatible launch if it fails.\n\nThe first start after turning it off converts its hard links back to regular files, so it may take a bit longer.';

  @override
  String get phoneTawcFailedHint =>
      'tawcroot failed to start, so compatible launch is in use. Stop the engine and re-enable to try again.';

  @override
  String get phoneTawcUnavailable => 'tawcroot isn’t included in this build, or Android is below 10';

  @override
  String get phoneLaunchTawcroot => 'tawcroot';

  @override
  String get phoneTawcLaunchFailed => 'tawcroot failed to start';

  @override
  String get phoneTawcUnsupported =>
      'This start’s settings aren’t supported by tawcroot yet, compatible launch for now';

  @override
  String get phoneActualLaunchMode => 'Current launch';

  @override
  String get phoneLaunchNotObserved => 'Not running';

  @override
  String get phoneLastLaunchSelection => 'Last launch';

  @override
  String get phoneDirectRejectedReason => 'Fallback reason';

  @override
  String get phoneLaunchFailureReason => 'Last failure';

  @override
  String get phoneReturnCompatible => 'Use compatible launch';

  @override
  String get phoneLaunchDirect => 'Direct launch';

  @override
  String get phoneLaunchCompatible => 'Compatible launch';

  @override
  String get phoneDirectIncompatibleFiles => 'Plugin files not tidied yet, compatible launch for now';

  @override
  String get phoneDirectNotEnoughSpace => 'Not enough storage, compatible launch for now';

  @override
  String get phoneDirectMigrationFailed => 'File tidy-up unfinished, compatible launch for now';

  @override
  String get phoneDirectLaunchFailed => 'Direct launch failed';

  @override
  String get phoneLaunchStartFailed => 'Didn\'t finish starting';

  @override
  String phoneLaunchExited(String code) {
    return 'Exit code $code';
  }

  @override
  String get phoneDndManualConnect => 'Connect by port';

  @override
  String get phoneDndConnectPortLabel => 'Connection port';

  @override
  String get phoneDndConnectPortHint =>
      'Enter the port after the colon under “IP address & port” on the Wireless debugging home screen—not the pairing dialog’s port.';

  @override
  String get phonePreviewTitle => 'Live background preview';

  @override
  String get phonePreviewDescription => 'Captures frames only while visible, stays on-device, and is view-only.';

  @override
  String get phonePreviewOpen => 'View background screen';

  @override
  String phonePreviewTask(String taskId) {
    return 'Preview task $taskId';
  }

  @override
  String get phonePreviewInUse => 'Another task is being previewed';

  @override
  String get phonePreviewOff => 'The task ended or preview is off';

  @override
  String get phonePreviewUnavailable => 'Preview is unavailable or the screen is protected';

  @override
  String get phonePreviewWaiting => 'Waiting for a new background frame';

  @override
  String get phoneViewportTitle => 'Background viewport';

  @override
  String get phoneViewportDescription =>
      'Applies to the next new background screen (including after handoff); the current one stays unchanged. Does not force apps to rotate.';

  @override
  String get phoneViewportPortrait => 'Portrait';

  @override
  String get phoneViewportLandscape => 'Landscape';

  @override
  String get phoneResumeTask => 'Allow phone control again';

  @override
  String get phoneResumeTaskHint => 'Allows future phone actions in this chat without replaying finished ones.';

  @override
  String get phoneResumeTaskFailed => 'Could not resume. The previous action may still be finishing.';

  @override
  String phoneStoppedTask(int task) {
    return 'Phone task $task stopped';
  }

  @override
  String get phoneTaskDrainingHint => 'Waiting for the previous action and background screen cleanup to finish.';

  @override
  String get phoneTaskCleanupFailedHint => 'Background screen cleanup unconfirmed—phone control stays blocked.';

  @override
  String phoneFinishingTask(int task) {
    return 'Phone task $task is finishing';
  }

  @override
  String get phoneCleanupRetry => 'Retry cleanup';

  @override
  String get phoneCleanupRetryFailed => 'Previous background screen cleanup still unconfirmed—screen stays reserved.';

  @override
  String get phoneSelfCheckTitle => 'Check phone control';

  @override
  String get phoneOperatorModelTitle => 'Fast phone control';

  @override
  String get phoneOperatorModelHint =>
      'Pick a fast model to decide each phone step (lowest thinking) while your chat model sets the goal.\n\nIf your chat model is already fast, leaving this off is quicker.';

  @override
  String get phoneOperatorModelOff => 'Off';

  @override
  String get phoneOperatorModelOffDetail => 'The chat model operates the phone itself';

  @override
  String get phoneSelfCheckTechnicalDetails => 'Technical details';

  @override
  String get phoneLocalOcrSummary =>
      'On-device recognition; results may go to your model. The SDK collects usage statistics.';

  @override
  String get phoneLocalOcrPrivacyDetails => 'Privacy details';

  @override
  String get phoneSelfCheckPartial => 'Partial check — only observed items have results';

  @override
  String get phoneTraceSelfCheckScope =>
      'Reads the current screen locally 3 times and verifies each saved timing record by reading it back (no model called). Independent of the background self-check above.';

  @override
  String get phoneTraceSelfCheckTiming =>
      'T spans from batch start to actual read completion (excluding save/readback); Σ is the sum of the 3 read intervals; R = T − Σ.\n\nThe sum check passes only when intervals are complete, ordered, and R ≥ 0. Measured 0 ms stays zero; non-zero is checked separately.';

  @override
  String get phoneSelfCheckScope =>
      'Uses the active channel and a temporary display. App launch, text input, screenshots, OCR, and MAIN disturbance aren’t tested. Passing cleanup alone doesn’t prove display creation.';

  @override
  String get phoneSelfCheckStart => 'Start check';

  @override
  String get phoneSelfCheckCancel => 'Request cancellation';

  @override
  String get phoneSelfCheckRefresh => 'Refresh status';

  @override
  String get phoneSelfCheckSave => 'Save sanitized report';

  @override
  String get phoneSelfCheckSaving => 'Saving…';

  @override
  String get phoneSelfCheckSaved => 'Report saved to Downloads/DSH-Go';

  @override
  String get phoneSelfCheckSaveFailed => 'Could not save the report.';

  @override
  String get phoneSelfCheckReportHint =>
      'Exported only when you save. Contains fixed results only—no screenshots, recognized text, logs, account data, or run IDs.';

  @override
  String phoneSelfCheckRunState(String state) {
    String _temp0 = intl.Intl.selectLogic(state, {
      'idle': 'Not started',
      'running': 'Running partial check',
      'cleaning': 'Cleaning up (cancel won’t undo sent input)',
      'done': 'Check ended; see Technical details',
      'cancelled': 'Cancelled; observed actions stay recorded',
      'other': 'Status unavailable',
    });
    return '$_temp0';
  }

  @override
  String phoneSelfCheckStepState(String state) {
    String _temp0 = intl.Intl.selectLogic(state, {
      'not_run': 'Not run / no observation',
      'running': 'Running',
      'pass': 'Observed pass',
      'fail': 'Failed',
      'skipped': 'Skipped',
      'unknown': 'Unconfirmed',
      'cancelled': 'Cancelled',
      'other': 'Unconfirmed',
    });
    return '$_temp0';
  }

  @override
  String phoneSelfCheckStage(String stage) {
    String _temp0 = intl.Intl.selectLogic(stage, {
      'device': 'Device preconditions',
      'channel': 'Selected channel',
      'display': 'Temporary background display',
      'input_probe': 'Touch receiver',
      'launch': 'App launch',
      'tree': 'Accessibility tree',
      'tap': 'App button tap',
      'scroll': 'App scrolling',
      'back': 'App back action',
      'text_ascii': 'Fixed ASCII input',
      'text_zh': 'Fixed Chinese input',
      'capture': 'Local pattern capture',
      'continuity': 'Limited controlled refresh',
      'main': 'Limited MAIN observations',
      'ocr': 'Local OCR',
      'cleanup': 'Strict cleanup',
      'other': 'Unknown item',
    });
    return '$_temp0';
  }

  @override
  String phoneSelfCheckReason(String reason) {
    String _temp0 = intl.Intl.selectLogic(reason, {
      'busy': 'Phone or channel is busy.',
      'unsupported': 'Device or privileged peer doesn’t support this check.',
      'cancelled': 'Request was cancelled or expired.',
      'disabled': 'Phone control is off.',
      'locked': 'Device is locked.',
      'identity': 'Original run or channel identity changed.',
      'invalid': 'Request or result couldn’t be verified.',
      'display': 'Temporary display wasn’t confirmed.',
      'input': 'Input delivery wasn’t confirmed; sent input isn’t retried.',
      'cleanup': 'Resource cleanup unconfirmed. Reconnect the channel and check again.',
      'denied': 'The system denied this action.',
      'timeout': 'Timed out; sent work may still complete.',
      'unavailable': 'Local state or selected channel is unavailable.',
      'target_unavailable': 'Couldn’t verify the fixed target. Finish cleanup before restarting.',
      'target_changed': 'Original target changed. Continue cleanup only.',
      'target_cleanup': 'Target cleanup unconfirmed. Reconnect the channel and check again.',
      'target_main': 'Target appeared on MAIN; remaining steps stopped. Complete cleanup.',
      'target_readback': 'Fixed target count or text readback mismatched. Don’t retry—complete cleanup.',
      'tree_cleanup': 'Tree cleanup unconfirmed. Reconnect the channel and check again.',
      'target_launch': 'Target launch denied or unconfirmed. Check the device and complete cleanup.',
      'frame_unavailable': 'No usable local pattern frame captured. Complete cleanup before restarting.',
      'frame_mismatch': 'Captured frame didn’t match this target and stage. Complete cleanup.',
      'continuity': 'Limited controlled refresh unconfirmed (not a frame-rate result).',
      'main_changed': 'MAIN samples changed (may include user actions). Complete cleanup; cause isn’t established.',
      'main_unchanged': 'No change at these finite samples; disturbance between samples remains unknown.',
      'main_incomplete': 'MAIN samples are incomplete; cannot prove zero disturbance.',
      'not_installed': 'OCR isn’t included in this check and wasn’t tested.',
      'other': 'Received an unrecognized result.',
    });
    return '$_temp0';
  }

  @override
  String get phoneSelfCheckTargetScope =>
      'Uses a temporary display and fixed local target to check launch, accessibility tree, and one button tap (text, scrolling, screenshots, and OCR aren’t tested).\n\nMAIN records observed failures only—never a pass. Cleanup alone doesn’t prove display creation.';

  @override
  String get phoneSelfCheckProfileChoice => 'Choose the next check (does not change the report below)';

  @override
  String phoneSelfCheckProfile(String profile) {
    String _temp0 = intl.Intl.selectLogic(profile, {
      'probe_b': 'Input receiver check (B)',
      'target_c1': 'Fixed target check (C1)',
      'target_c2': 'Fixed input and frames (C2)',
      'other': 'Unknown profile',
    });
    return '$_temp0';
  }

  @override
  String phoneSelfCheckReportProfile(String profile) {
    String _temp0 = intl.Intl.selectLogic(profile, {
      'probe_b': 'Report profile: input receiver (B)',
      'target_c1': 'Report profile: fixed target (C1)',
      'target_c2': 'Report profile: fixed input and frames (C2)',
      'other': 'Report profile: unconfirmed',
    });
    return '$_temp0';
  }

  @override
  String get phoneSelfCheckTargetC2Scope =>
      'Uses a fixed local target to check launch, accessibility tree, one tap, ASCII/Chinese ACTION_SET_TEXT replace-and-readback, local pattern capture, and limited controlled refresh (not FPS or smoothness).\n\nFinite MAIN samples can’t prove zero disturbance between samples. OCR, touch probe, scrolling, and back aren’t tested; cleanup alone doesn’t prove display creation.';

  @override
  String phoneTaskWaiting(int taskId) {
    return 'Task $taskId · Waiting for resources';
  }

  @override
  String phoneTaskWaitingApp(String packageName, int seconds) {
    return 'Waiting for app $packageName · $seconds seconds elapsed.';
  }

  @override
  String phoneTaskWaitingUnknown(int seconds) {
    return 'Waiting for the interface (app identity unconfirmed) · $seconds seconds elapsed.';
  }

  @override
  String phoneTaskWaitingScreen(String screen, int seconds) {
    return 'Waiting for $screen · $seconds seconds elapsed.';
  }

  @override
  String get phoneTaskMainResource => 'the main screen';

  @override
  String get phoneTaskBackgroundResource => 'the background screen';

  @override
  String get phoneInterruptionTitle => 'Previous phone tasks did not confirm completion';

  @override
  String get phoneInterruptionLoading => 'Reading interrupted task records…';

  @override
  String get phoneInterruptionStorageError =>
      'Couldn’t save or read task records. Retry—this doesn’t mean background resources were freed.';

  @override
  String get phoneInterruptionCorrupt =>
      'Previous actions may already have run. Rebuilding only fixes this damaged record and replays nothing.';

  @override
  String get phoneInterruptionRebuild => 'Rebuild record';

  @override
  String get phoneInterruptionNoticeTitle => 'Last phone task was cut off';

  @override
  String get phoneInterruptionUnknownAction => 'Action not recorded';

  @override
  String phoneInterruptionHint(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count tasks hadn’t finished when the app closed (the latest is shown above), so their actions may already have happened. Check the apps they were using.',
      one: 'This task hadn’t finished when the app closed, so its action may already have happened. Check the app it was using.',
    );
    return '$_temp0\nPhone control still works. Clearing this record doesn’t redo anything.';
  }

  @override
  String get phoneInterruptionAcknowledge => 'Checked, keep using';

  @override
  String get phoneInterruptionRetry => 'Retry saving or reading';

  @override
  String get phoneInterruptionActionFailed => 'Task records are not confirmed yet. Please retry.';

  @override
  String get phoneLocalOcrTitle => 'Text recognition';

  @override
  String get phoneAutoDismissTitle => 'Close pop-ups automatically';

  @override
  String get phoneAutoDismissSummary =>
      'Auto-taps buttons like “Skip”, “Not now”, or “Got it” while waiting for pages—no model call needed.';

  @override
  String get phoneLocalOcrUnknown => 'This setting could not be read. Refresh and try again.';

  @override
  String get phoneLocalOcrDisclosure =>
      'Runs on-device—screenshots and text never go to Google. Google’s SDK collects usage stats like device model, app version, and latency.';

  @override
  String get phoneLocalOcrDetails =>
      'On by default. When off, OCR won’t load or initialize the SDK or start new runs (in-flight work may still finish). Remote QR pairing initializes the shared SDK independently without turning OCR on.\n\nScreenshots and recognized text may go to your configured model. Turning this off doesn’t uninstall the SDK or guarantee clearing or halting previously collected SDK stats.';

  @override
  String get phoneBackgroundParallelTitle => 'Background task limit';

  @override
  String phoneBackgroundParallelStatus(int configured, int effective, int held) {
    return 'Limit: $configured · Available: $effective · In use: $held';
  }

  @override
  String get phoneBackgroundParallelDescription =>
      'Lowering the limit keeps running tasks; new ones still wait for app and main-screen availability.';

  @override
  String phoneBackgroundParallelChoice(int limit) {
    return '$limit background task slots';
  }

  @override
  String get phoneBackgroundParallelOff => 'The background channel is off. Saving this preference does not turn it on.';

  @override
  String get phoneBackgroundParallelUnsupported => 'Background operation is unavailable on this device.';

  @override
  String get phoneBackgroundParallelConnection => 'A connection is required before a new background task can start.';

  @override
  String get phoneBackgroundParallelBusy =>
      'The background channel is being prepared or maintained. New tasks cannot start yet.';

  @override
  String get phoneGateRetest => 'Check this channel again';

  @override
  String get phoneBackgroundParallelSerial =>
      'This connection supports one background slot. Your preference remains saved.';

  @override
  String get phoneSkillBundlePublishedUnverified =>
      'The files were published, but full verification has not succeeded. Do not save again.';

  @override
  String get phoneSkillBundleUnknown =>
      'The save result is not confirmed. Files may already have been written. Do not save again.';

  @override
  String phoneSkillBundleRevision(String revision) {
    return 'Route revision: $revision';
  }

  @override
  String get phoneSkillReplayReview => 'Review phone route';

  @override
  String get phoneSkillReplaySourceChanged =>
      'Local session or connection changed. Re-select from your current local chat.';

  @override
  String get phoneSkillReplayUnavailable =>
      'This route can’t run in controlled mode on this phone, but still works as a regular skill template.';

  @override
  String get phoneSkillReplayConfirm => 'I have reviewed this route and the app selected for this use.';

  @override
  String get phoneSkillReplayToComposer => 'Insert into this conversation';

  @override
  String phoneSkillReplayStartText(String request) {
    return 'A phone route has been selected and reviewed locally. Call only mcp__phone__replay with $request. If unavailable or refused, hand back to the user/model; do not replay it as ordinary actions.';
  }

  @override
  String get phoneSkillReplayQueue => 'Send route (queue)';

  @override
  String get phoneSkillReplayQueued => 'Route message accepted or queued—not yet a sign of successful execution.';

  @override
  String get phoneSkillReplaySendUncertain => 'Route delivery unconfirmed; not auto-replayed. Check the original chat.';

  @override
  String get phoneIosServiceTitle => 'iOS automation service';

  @override
  String get phoneIosServiceHint =>
      'Starts on demand after approval and stops when done, clearing the system “Automation Running” banner.';

  @override
  String get phoneIosSetupHint => 'Keep LocalDevVPN connected. On first use, allow control for 30 minutes.';

  @override
  String get phoneIosReturnHint =>
      'Return to this conversation when the task finishes, then stop the phone-control service.';

  @override
  String get phoneIosNeedsSetup => 'Runner not ready. Verify the local engine and developer setup.';

  @override
  String get phoneTaskResultReady => 'Task complete · View result';

  @override
  String get phoneTaskEndedResult => 'Task ended · View result';

  @override
  String get phoneBackgroundGuideTitle => 'Confirmations and return';

  @override
  String get phoneBackgroundGuideSubtitle => 'See confirmations and task results in time';

  @override
  String get phoneBackgroundGuideBody =>
      'When your approval is needed, a DSH Go card pops up; otherwise it sends a notification or switches back to the app.\n\nAllow phone-control notifications and pop-up alerts in system settings.';

  @override
  String get phoneBackgroundOemHint =>
      'In DSH Go\'s system permissions, allow “Display pop-up windows in the background” (if available; names vary by phone) so the app can return automatically.';

  @override
  String get phoneBackgroundReturnHint =>
      'If the app doesn\'t return when done, tap “Task complete · View result”. If notifications or background pop-ups are blocked, switch back to DSH Go manually.';

  @override
  String get phoneBackgroundGotIt => 'Got it';

  @override
  String get phoneBackgroundOpenSettings => 'Open system settings';

  @override
  String get phoneBackgroundNotificationBlocked => 'Allow pop-up alerts for phone-control notifications';

  @override
  String get phonePrivilegedUpgrade => 'This version doesn\'t support that privileged channel. Update DSH Go.';

  @override
  String get phonePrivilegedSui => 'Sui';

  @override
  String get phonePrivilegedRoot => 'Root';

  @override
  String get phonePrivilegedSuiDescription => 'Uses the Sui module interface; asks for permission only when you tap.';

  @override
  String get phonePrivilegedRootDescription =>
      'Works with Magisk, KernelSU, or APatch. Runs its first root command only after you pick it.';

  @override
  String get phonePrivilegedRootPrepare => 'Authorize root';

  @override
  String get phonePrivilegedRootUnchecked => 'Not checked';

  @override
  String get phonePrivilegedGrantRoot => 'Grant with root';

  @override
  String get phonePrivilegedGrantSui => 'Grant with Sui';

  @override
  String get phonePrivilegedGrantSuiPermission => 'Authorize Sui, then grant';

  @override
  String get phonePrivilegedSuggested => 'Suggested';

  @override
  String get phonePrivilegedRootRiskTitle => 'Give DSH Go root access?';

  @override
  String get phonePrivilegedRootRiskBody =>
      'Magisk, KernelSU, or APatch will prompt you. Once allowed, DSH Go runs its background service as root.\n\nIt auto-renews after a disconnect or restart only if “Keep root channel” is on.';

  @override
  String phoneKeepTitle(String mode) {
    String _temp0 = intl.Intl.selectLogic(mode, {
      'shizuku': 'Keep Shizuku channel',
      'sui': 'Keep Sui channel',
      'root': 'Keep root channel',
      'adb': 'Keep Direct ADB channel',
      'other': 'Keep this channel',
    });
    return '$_temp0';
  }

  @override
  String get phoneKeepRootDescription =>
      'After a drop, an app restart or a reboot, DSH Go asks your root manager again by itself. The manager still decides.';

  @override
  String get phoneKeepSharedDescription =>
      'After a drop, an app restart or a reboot, DSH Go reconnects with the permission it already has. It never asks for permission.';

  @override
  String get phoneKeepAdbDescription =>
      'After a drop, an app restart or a reboot, DSH Go reconnects over Wi‑Fi with the existing pairing. With the permission from “Restore accessibility automatically”, it also tries once to turn on wireless debugging.';

  @override
  String get phoneKeepRestoring => 'Reconnecting';

  @override
  String get phoneKeepWaiting => 'Waiting for the channel';

  @override
  String get phoneKeepWaitingService => 'Waiting for the service to run';

  @override
  String get phoneKeepWaitingPermission => 'Not authorized. Reconnects once you grant it.';

  @override
  String get phoneKeepWaitingNetwork => 'Waiting for Wi‑Fi';

  @override
  String get phoneKeepNotPaired => 'Not paired. Pair wireless debugging first.';

  @override
  String get phoneKeepFailed => 'Couldn’t reconnect. Tries again when you open the app or start a task.';

  @override
  String get phoneSkillsTitle => 'Phone skills';

  @override
  String get phoneSkillImport => 'Import a phone skill';

  @override
  String get phoneSkillImportHint => 'Choose a UTF-8 .md file';

  @override
  String get phoneSkillImportPreview => 'Import preview';

  @override
  String get phoneSkillImportPreviewHint => 'This is what will be saved. Importing does not run a phone task.';

  @override
  String get phoneSkillImportConfirm => 'Import skill';

  @override
  String get phoneSkillImportDone => 'Phone skill imported';

  @override
  String get phoneSkillImportExtension => 'Choose a .md file.';

  @override
  String get phoneSkillImportEncoding => 'The file is not valid UTF-8 text.';

  @override
  String get phoneSkillImportFileTooLarge => 'The file is too large. The limit is 96 KiB.';

  @override
  String get phoneSkillImportTextTooLong => 'The skill text is too long. The limit is 32,768 UTF-16 code units.';

  @override
  String get phoneSkillImportReadFailed => 'Could not read the file. Choose a file again.';

  @override
  String get phoneSkillImportInvalid => 'This is not a valid phone skill. Check the skill metadata and body format.';

  @override
  String get phoneSkillImportDuplicate =>
      'A skill with this name already exists and was not overwritten. Change the skill name in the file and import again.';

  @override
  String get phoneSkillImportCheckList =>
      'There was a problem saving. Check the list first to see if the skill was imported.';

  @override
  String get phoneSkillsSummaryNone => 'Things DSH gets done become skills here';

  @override
  String phoneSkillsSummary(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count skills learned',
      one: '1 skill learned',
    );
    return '$_temp0';
  }

  @override
  String phoneSkillsSummaryDrafts(int count, int drafts) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count skills', one: '1 skill');
    return '$_temp0 · $drafts to review';
  }

  @override
  String get phoneSkillsLearn => 'Learn from what DSH does';

  @override
  String get phoneSkillsLearnHint => 'Tasks that work out become drafts; DSH uses one only after you accept it';

  @override
  String get phoneSkillsLearnOffHint => 'While off, no new drafts; accepted skills still work';

  @override
  String get phoneSkillsTabMine => 'My skills';

  @override
  String phoneSkillsTabDrafts(int count) {
    return 'To review $count';
  }

  @override
  String get phoneSkillsTabDraftsNone => 'To review';

  @override
  String get phoneSkillsEmpty =>
      'No skills yet. When phone control gets something done, DSH drafts a skill for you to accept.';

  @override
  String get phoneSkillsDraftsEmpty => 'Nothing to review';

  @override
  String get phoneSkillsFootnote =>
      'A skill is a how-to note for DSH: next time it does the same kind of thing, it reads the note first. The more it\'s used, the better DSH gets.';

  @override
  String phoneSkillStateActive(int uses) {
    String _temp0 = intl.Intl.pluralLogic(
      uses,
      locale: localeName,
      other: 'In use · used $uses times',
      one: 'In use · used once',
    );
    return '$_temp0';
  }

  @override
  String get phoneSkillStateTrial => 'On trial · not proven yet';

  @override
  String get phoneSkillStateSuspended => 'Turned off';

  @override
  String get phoneSkillStateSuspendedMisses => 'Turned off · not working lately';

  @override
  String get phoneSkillSourceWritten => 'Added manually';

  @override
  String get phoneSkillUse => 'Use this skill';

  @override
  String get phoneSkillLearnedTitle => 'DSH learned a new way to do this';

  @override
  String phoneSkillUpdateTitle(String name) {
    return 'DSH wants to improve “$name”';
  }

  @override
  String get phoneSkillAccept => 'Accept';

  @override
  String get phoneSkillAcceptUpdate => 'Accept the change';

  @override
  String get phoneSkillEditDraft => 'Edit';

  @override
  String get phoneSkillDiscard => 'Discard';

  @override
  String get phoneSkillDiscarded => 'Draft discarded';

  @override
  String phoneSkillAccepted(String name) {
    return 'Accepted “$name”; it\'s on trial';
  }

  @override
  String get phoneSkillOpenSource => 'Open that chat';

  @override
  String get phoneSkillLegacyTitle => 'Saved earlier';

  @override
  String get phoneSkillLegacyHint => 'Templates from the old version. DSH doesn\'t use them; you can delete them';

  @override
  String get phoneSkillDelete => 'Delete skill';

  @override
  String phoneSkillDeleteTitle(String name) {
    return 'Delete “$name”?';
  }

  @override
  String get phoneSkillDeleteBody => 'DSH will stop using it.';

  @override
  String get phoneSkillRestore => 'Restore previous version';

  @override
  String get phoneSkillRestored => 'Previous version restored';

  @override
  String get phoneSkillUseInChat => 'Use in a chat';

  @override
  String get phoneSkillSaved => 'Saved';

  @override
  String get phoneSkillSectionEntry => 'Where to start';

  @override
  String get phoneSkillSectionSteps => 'Steps';

  @override
  String get phoneSkillSectionPitfalls => 'Watch out for';

  @override
  String get phoneSkillSectionSuccess => 'Done when';

  @override
  String get phoneSkillSectionHandoff => 'Stop and hand back when';

  @override
  String get phoneSkillFieldName => 'Name';

  @override
  String get phoneSkillFieldDescription => 'What it does';

  @override
  String get phoneSkillFieldWhen => 'When to use it';

  @override
  String get phoneSkillEditHint =>
      'Write specific names, numbers and text as <placeholder>; DSH fills them in from each request.';

  @override
  String get phoneSkillRecent => 'Recent runs';

  @override
  String get phoneSkillRecentNone => 'Not used yet';

  @override
  String get phoneSkillRecentOk => 'worked';

  @override
  String get phoneSkillRecentMiss => 'failed';

  @override
  String get phoneSkillRecentVoid => 'not counted';

  @override
  String get phoneSkillRecentSeparator => ', ';

  @override
  String get phoneSkillErrorChanged =>
      'The skill changed meanwhile, so this edit didn\'t overwrite it. Go back and look again.';

  @override
  String get phoneSkillErrorInvalid => 'A section is empty or malformed; fill in every section and save again.';

  @override
  String get phoneSkillErrorSensitive => 'It contains a password or code; remove it and save again.';

  @override
  String get phoneSkillErrorUnavailable => 'Phone skills are unavailable right now; try again later.';

  @override
  String phoneSkillPromoted(String name) {
    return '“$name” worked, so it\'s in regular use now';
  }

  @override
  String phoneSkillSuspended(String name) {
    return '“$name” hasn\'t been working, so it\'s turned off for now';
  }

  @override
  String get phoneSkillTurnOn => 'Turn on';

  @override
  String phoneSkillApps(String apps) {
    return 'For $apps';
  }

  @override
  String get phoneSkillUndo => 'Undo';

  @override
  String get searchKwPhoneSkills => 'skills, learn, habits, how-to, saved skills';

  @override
  String get phoneSkillScriptTitle => 'Replay script';

  @override
  String phoneSkillScriptStepCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count steps', one: '1 step');
    return '$_temp0';
  }

  @override
  String get phoneSkillScriptParameters => 'Parameters';

  @override
  String get phoneSkillScriptStepsTitle => 'Steps';

  @override
  String phoneSkillScriptParamFrom(String label) {
    return 'From the “$label” field';
  }

  @override
  String get phoneSkillScriptNote =>
      'This script was learned from a task you completed. A replay runs the steps in order on the phone and hands over to the model at the first step that doesn\'t match.';

  @override
  String get phoneSkillScriptRelearn =>
      'The app has been updated since. It will be relearned the next time a replay goes off track.';

  @override
  String phoneSkillStepOpen(String app) {
    return 'Open $app';
  }

  @override
  String phoneSkillStepTap(String target) {
    return 'Tap $target';
  }

  @override
  String phoneSkillStepLongPress(String target) {
    return 'Long-press $target';
  }

  @override
  String phoneSkillStepType(String target, String text) {
    return 'Type $text into $target';
  }

  @override
  String phoneSkillStepTypeFocused(String text) {
    return 'Type $text';
  }

  @override
  String get phoneSkillStepSubmit => ' and submit';

  @override
  String phoneSkillStepScroll(String dir) {
    return 'Scroll $dir';
  }

  @override
  String phoneSkillStepKey(String key) {
    return 'Press $key';
  }

  @override
  String phoneSkillStepWait(String condition) {
    return 'Wait until $condition';
  }

  @override
  String phoneSkillStepCollect(String target) {
    return 'Collect the items in $target';
  }

  @override
  String phoneSkillStepCollectUntil(String target, String until) {
    return 'Collect the items in $target until $until appears';
  }

  @override
  String get phoneSkillStepRead => 'Read the screen';

  @override
  String get phoneSkillStepOptional => ' (if present)';

  @override
  String phoneSkillStepExpect(String condition) {
    return 'Then: $condition';
  }

  @override
  String phoneSkillConditionExists(String target) {
    return '$target appears';
  }

  @override
  String phoneSkillConditionGone(String target) {
    return '$target disappears';
  }

  @override
  String phoneSkillConditionApp(String app) {
    return '$app is open';
  }

  @override
  String get phoneSkillConditionChanged => 'the screen changes';

  @override
  String phoneSkillConditionTextEquals(String target, String text) {
    return '$target shows $text';
  }

  @override
  String get phoneSkillConditionOr => ' or ';

  @override
  String get phoneSkillConditionAnd => ' and ';

  @override
  String phoneSkillQuoted(String text) {
    return '“$text”';
  }

  @override
  String get phoneSkillTargetAny => 'a control';

  @override
  String get phoneSkillTargetFocused => 'the focused field';

  @override
  String phoneSkillTargetWithin(String target, String container) {
    return '$target in $container';
  }

  @override
  String phoneSkillTargetIndex(String target, int n) {
    return '$target #$n';
  }

  @override
  String get phoneSkillRoleButton => 'button';

  @override
  String get phoneSkillRoleInput => 'text field';

  @override
  String get phoneSkillRoleList => 'list';

  @override
  String get phoneSkillRoleTab => 'tab';

  @override
  String get phoneSkillRoleSwitch => 'switch';

  @override
  String get phoneSkillRoleCheckbox => 'checkbox';

  @override
  String get phoneSkillRoleImage => 'image';

  @override
  String get phoneSkillRoleLink => 'link';

  @override
  String get phoneSkillDirUp => 'up';

  @override
  String get phoneSkillDirDown => 'down';

  @override
  String get phoneSkillDirLeft => 'left';

  @override
  String get phoneSkillDirRight => 'right';

  @override
  String get phoneSkillKeyBack => 'Back';

  @override
  String get phoneSkillKeyHome => 'Home';

  @override
  String get phoneSkillKeyEnter => 'Enter';

  @override
  String phoneSkillConditionGroup(String text) {
    return '($text)';
  }

  @override
  String phoneSkillStepPageCap(int pages) {
    String _temp0 = intl.Intl.pluralLogic(
      pages,
      locale: localeName,
      other: ', up to $pages pages',
      one: ', up to 1 page',
    );
    return '$_temp0';
  }

  @override
  String phoneSkillStepScrollIn(String target, String dir) {
    return 'Scroll $dir in $target';
  }

  @override
  String get phoneSkillScriptRemove => 'Stop replaying';

  @override
  String get phoneSkillScriptRemoveTitle => 'Stop replaying this skill?';

  @override
  String get phoneSkillScriptRemoveBody =>
      'The script is removed and the skill stays; the model will do it step by step. To bring it back, use Restore previous version on the skill page.';

  @override
  String get phoneSkillScriptRemoveConfirm => 'Stop replaying';

  @override
  String get phoneSkillScriptRemoved => 'The model will now do it step by step';

  @override
  String get phoneSkillScriptRenameTitle => 'Parameter name';

  @override
  String get phoneSkillScriptRenameHint => 'The model passes the value under this name when replaying';

  @override
  String get phoneSkillScriptRenamed => 'Renamed';

  @override
  String get phoneSkillScriptGone => 'This skill no longer has a replay script.';

  @override
  String get phoneModeTitle => 'How DSH confirms';

  @override
  String get phoneModeMessage => 'You can change this in Settings anytime';

  @override
  String get phoneModeAsk => 'Ask me at key steps';

  @override
  String get phoneModeAskHint => 'Before a new app, sending, deleting or paying';

  @override
  String get phoneModeAuto => 'Fully automatic';

  @override
  String get phoneModeAutoHint => 'Never asks, never interrupts';

  @override
  String get phoneModeAutoNoteTitle => 'These stay with you';

  @override
  String get phoneModeAutoNote =>
      'System settings and permission pages, passwords and verification codes, and DSH Go itself stay with you. Banking and payment apps are off limits by default; you can change that in Settings.';

  @override
  String get phoneModeAutoUnlockNote =>
      'To let AI handle system settings, passwords and the like, turn it on in Settings › Phone control › Lift limits.';

  @override
  String get phoneModeConfirmAuto => 'Go fully automatic';

  @override
  String get phoneYoursTitle => 'These stay with you';

  @override
  String get phoneYoursSystem => 'System settings and permission pages';

  @override
  String get phoneYoursSecrets => 'Passwords and verification codes';

  @override
  String get phoneYoursOwnApp => 'DSH Go itself';

  @override
  String get phoneYoursDenyList => 'Apps set to Hands off in App rules, banking and payment by default';

  @override
  String get phoneUnlockTitle => 'Lift limits';

  @override
  String get phoneUnlockSubtitle => 'Let AI do what’s yours by default';

  @override
  String get phoneUnlockSystem => 'System settings';

  @override
  String get phoneUnlockSystemHint => 'Permissions, installers, security center, notifications';

  @override
  String get phoneUnlockSecrets => 'Passwords and codes';

  @override
  String get phoneUnlockSecretsHint => 'Fill in passwords, verification and payment codes';

  @override
  String get phoneUnlockOwnApp => 'DSH Go itself';

  @override
  String get phoneUnlockOwnAppHint => 'Read and open DSH Go’s screens';

  @override
  String get phoneUnlockBusy => 'Can’t turn on while a task is running';

  @override
  String get phoneUnlockFootnote => 'Once on, the consequences are yours. Turn on only when needed, and off when done.';

  @override
  String get phoneUnlockBanks => 'Banking and payment apps';

  @override
  String get phoneUnlockBanksHint => 'Change in App rules';

  @override
  String get phoneUnlockNone => 'None on';

  @override
  String phoneUnlockCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count on', one: '1 on');
    return '$_temp0';
  }

  @override
  String get phoneUnlockedBadge => 'Limits lifted';

  @override
  String get phoneUnlockConfirmSystemTitle => 'Let AI operate system settings?';

  @override
  String get phoneUnlockConfirmSecretsTitle => 'Let AI fill in passwords and codes?';

  @override
  String get phoneUnlockConfirmOwnAppTitle => 'Let AI read DSH Go itself?';

  @override
  String get phoneUnlockCanTitle => 'Once on, AI can';

  @override
  String get phoneUnlockRiskTitle => 'What could go wrong';

  @override
  String get phoneUnlockDisclaimerTitle => 'Disclaimer';

  @override
  String get phoneUnlockSystemCan1 =>
      'Open and change system settings, including permissions, accessibility and developer options';

  @override
  String get phoneUnlockSystemCan2 => 'Install, update or uninstall apps in the installer';

  @override
  String get phoneUnlockSystemCan3 =>
      'Tap in the security center and the notification shade, including buttons on notifications';

  @override
  String get phoneUnlockSystemRisk1 =>
      'Malicious instructions in a web page, message or file could lead AI to turn off protections, grant permissions to other apps or install apps';

  @override
  String get phoneUnlockSystemRisk2 => 'Network, account or security settings changed by mistake are yours to restore';

  @override
  String get phoneUnlockSecretsCan1 => 'Type into password, verification-code and payment-code fields';

  @override
  String get phoneUnlockSecretsCan2 => 'Use codes it sees in chats, texts or notifications to sign in or verify';

  @override
  String get phoneUnlockSecretsCan3 => 'The action log shows •••• and never what was typed';

  @override
  String get phoneUnlockSecretsRisk1 =>
      'Malicious instructions could lead AI to enter a code somewhere else, letting someone into your account';

  @override
  String get phoneUnlockSecretsRisk2 => 'It could complete a payment or transfer you didn’t intend';

  @override
  String get phoneUnlockOwnAppCan1 => 'Open DSH Go’s pages; tapping and typing stay blocked';

  @override
  String get phoneUnlockOwnAppCan2 => 'Read conversations and settings on DSH Go’s screens';

  @override
  String get phoneUnlockOwnAppRisk1 => 'Text on these screens could carry instructions that mislead the AI';

  @override
  String get phoneUnlockOwnAppRisk2 => 'What’s on these screens is sent to the model';

  @override
  String get phoneUnlockDisclaimer1 => 'Once on, AI can do the above without anyone confirming.';

  @override
  String get phoneUnlockDisclaimer2 => 'AI can be misled by content in web pages, messages or files.';

  @override
  String get phoneUnlockDisclaimer3 =>
      'Any resulting loss to your accounts, money, data or device is yours to bear. DSH Go and its developers accept no liability.';

  @override
  String get phoneUnlockDisclaimer4 => 'Turn it on only when you need it, and off when you’re done.';

  @override
  String get phoneUnlockDisclaimer5 =>
      'We advise against turning it on for a device that holds payment or banking details.';

  @override
  String get phoneUnlockHold => 'I understand the risks, turn on';

  @override
  String get phoneUnlockHoldHint => 'Press and hold for about 1.5 seconds';

  @override
  String phoneUnlockOnNotice(String name) {
    return '“$name” is on';
  }

  @override
  String phoneUnlockOffNotice(String name) {
    return '“$name” is off';
  }

  @override
  String get searchKwPhoneUnlock => 'lift limits,unlock,passwords,codes,system settings,itself,risk,disclaimer';

  @override
  String get pluginConfigUnsaved => 'Unsaved';

  @override
  String get pluginConfigSecretSet => 'Set';

  @override
  String get pluginConfigAdvanced => 'Advanced';

  @override
  String get pluginConfigSearchHint => 'Search settings';

  @override
  String get pluginConfigNoMatch => 'No matching settings';

  @override
  String get pluginConfigOpenWeb => 'Set up on the web';

  @override
  String get pluginConfigOpenWebHint => 'The plugin\'s own page';

  @override
  String get pluginConfigResetAll => 'Reset all to defaults';

  @override
  String get pluginConfigResetAllTitle => 'Reset all to defaults?';

  @override
  String get pluginConfigReset => 'Reset';

  @override
  String pluginConfigChanges(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count changes', one: '1 change');
    return '$_temp0';
  }

  @override
  String get pluginConfigAppliesOnReload => 'Saving reloads the plugin';

  @override
  String get pluginConfigSaving => 'Saving…';

  @override
  String get pluginConfigReloading => 'Reloading…';

  @override
  String get pluginConfigApplied => 'Applied';

  @override
  String get pluginConfigFailed => 'Didn\'t take effect';

  @override
  String get pluginConfigRestored => 'Previous settings restored';

  @override
  String get pluginConfigStopped => 'Didn\'t take effect, and the previous settings couldn\'t be restored';

  @override
  String get pluginConfigRestore => 'Restore';

  @override
  String get pluginConfigDiscard => 'Discard';

  @override
  String get pluginConfigNotStarted => 'The plugin didn\'t start';

  @override
  String get pluginConfigNone => 'Nothing to set';

  @override
  String get pluginConfigInvalidOperation => 'This change can\'t be applied';

  @override
  String get pluginConfigGone => 'The plugin is no longer running. Refreshed.';

  @override
  String get pluginConfigUnknown => 'Connection lost. Settings reloaded.';

  @override
  String get pluginConfigUnsupported => 'Can\'t be set here yet';

  @override
  String get pluginConfigSecretUnbound => 'Needs plugin support';

  @override
  String get pluginConfigListFailed => 'Couldn\'t read the plugin list. Try again later.';

  @override
  String get pluginConfigListUpdating => 'The plugin list is updating. Try again in a moment.';

  @override
  String get pluginConfigFixed => 'Set by configuration file';

  @override
  String get pluginConfigFixedNote => 'Set by a configuration file. View only here.';

  @override
  String get pluginConfigReadOnly => 'Read-only';

  @override
  String pluginConfigEntryTitle(String bundle, String entry) {
    return '$bundle · $entry';
  }

  @override
  String get pluginConfigNameSpeechToText => 'Speech recognition';

  @override
  String get pluginConfigNameSenseVoice => 'SenseVoice recognition';

  @override
  String get pluginConfigNameSpeechApi => 'Transcription API';

  @override
  String get pluginConfigNameTranslator => 'Translation service';

  @override
  String get pluginConfigNameSessionIndex => 'Session index';

  @override
  String get pluginConfigNameSessionSearchTool => 'Session search tool';

  @override
  String get pluginConfigNameTerminalService => 'Terminal service';

  @override
  String get pluginConfigNameTerminalBash => 'Bash terminal';

  @override
  String get pluginConfigNameTerminalPwsh => 'PowerShell terminal';

  @override
  String get pluginConfigNameTerminalTools => 'Terminal tools';

  @override
  String get pluginConfigNameWorktree => 'Worktree manager';

  @override
  String get pluginConfigNameWorktreeTools => 'Worktree tools';

  @override
  String get pluginConfigNameRalphWorkflow => 'Workflow engine';

  @override
  String get pluginConfigNameRalphTools => 'Ralph tools';

  @override
  String get plugInputRequired => 'Complete this field';

  @override
  String get plugInputInvalidValue => 'Invalid value';

  @override
  String get plugInputNumber => 'Enter a valid number';

  @override
  String plugInputBounds(String min, String max) {
    return 'Enter a value from $min to $max';
  }

  @override
  String plugInputLength(int min, int max) {
    return 'Use $min–$max characters';
  }

  @override
  String get plugInputPattern => 'Check the format';

  @override
  String get plugInputDate => 'Choose a valid date';

  @override
  String get plugInputTime => 'Choose a valid time';

  @override
  String get plugInputUnavailable => 'This component is not supported here';

  @override
  String get plugInputNoPassword => 'Plugins cannot use password fields';

  @override
  String get plugInputBadBinding => 'Input binding must be a field path under data';

  @override
  String get plugInputDuplicateBinding => 'Each field can bind to only one input';

  @override
  String get plugInputNamedPattern => 'Use a built-in validation pattern';

  @override
  String get plugInputNestedForm => 'Forms cannot be nested';

  @override
  String get plugInputSubmitMissing => 'Form needs a submit action';

  @override
  String get plugInputTooLarge => 'Too much content. Shorten it and try again';

  @override
  String get plugInputCheckFields => 'Check the highlighted fields';

  @override
  String get plugInputFailed => 'Not saved. Try again';

  @override
  String get plugInputSubmit => 'Save';

  @override
  String get plugInputChoose => 'Choose';

  @override
  String get plugInputPrevious => 'Previous';

  @override
  String get plugInputNext => 'Next';

  @override
  String plugInputDecrease(String label) {
    return 'Decrease $label';
  }

  @override
  String plugInputIncrease(String label) {
    return 'Increase $label';
  }

  @override
  String plugInputRating(String label, int value, int max) {
    return '$label: $value out of $max';
  }

  @override
  String get plugInputFormula => 'Invalid formula or formula limit exceeded';

  @override
  String get plugInputDatePicker => 'Plugin date';

  @override
  String get plugInputTimePicker => 'Plugin time';

  @override
  String get plugInputChoices => 'Plugin choices';

  @override
  String get plugInputGestureRequired => 'This effect requires a user tap';

  @override
  String get seamsTitle => 'In-app interface';

  @override
  String get seamsOverlay => 'Chat overlay';

  @override
  String get seamsOverlayNote => 'Stays over the chat and yields when memory is tight';

  @override
  String get seamsSidebarPage => 'Sidebar entry';

  @override
  String get seamsSettingsPage => 'Plugin settings page';

  @override
  String get seamsDetailPage => 'Plugin detail extension';

  @override
  String get pluginsOperationHostChanged => 'Host changed — nothing was done';

  @override
  String get pluginsReloadLocal => 'Restart engine to reload';

  @override
  String get pluginsReloadInterrupts => 'Interrupts running tasks';

  @override
  String pluginsReloadConfirm(String name) {
    return 'Reload “$name”?';
  }

  @override
  String get pluginsReloadExplanation =>
      'This restarts the local engine and reloads plugins. Running tasks will be interrupted.';

  @override
  String get pluginsReloadProceed => 'Restart and reload';

  @override
  String get pluginsReloadRequested => 'Engine restart requested';

  @override
  String get pluginsReloadChanged => 'The host or plugin state changed. Try again.';

  @override
  String get pluginsReloadFailed => 'Couldn’t restart the engine. Check its logs.';

  @override
  String get pluginsFile => 'File';

  @override
  String get pluginsChat => 'Chat';

  @override
  String get pluginsImage => 'Image';

  @override
  String get pluginsNamespaceDefaultModel => 'Default model';

  @override
  String get pluginsNamespaceDefaultPreset => 'Default preset';

  @override
  String get pluginsNamespaceAgent => 'Agent';

  @override
  String get pluginsNamespaceSubagent => 'Subagent';

  @override
  String get pluginsNamespaceSubagentModels => 'Subagent models';

  @override
  String get pluginsNamespaceDeepSeekModel => 'DeepSeek model';

  @override
  String get pluginsNamespaceAccountModel => 'DeepSeek account model';

  @override
  String get pluginsNamespaceCustomModels => 'Custom model service';

  @override
  String get pluginsNamespaceNetwork => 'Internet access';

  @override
  String get pluginsNamespaceWebSearch => 'Web search';

  @override
  String get pluginsNamespaceSearchApi => 'Web search API';

  @override
  String get pluginsNamespaceCommands => 'Command execution';

  @override
  String get pluginsNamespacePermissions => 'Permissions';

  @override
  String get pluginsNamespaceChatLog => 'Chat log';

  @override
  String get pluginsNamespaceThinkingTranslation => 'Thinking translation';

  @override
  String get pluginsNamespaceTranslation => 'Translation';

  @override
  String get pluginsNamespaceLanguage => 'Language';

  @override
  String get pluginsNamespaceWebAppearance => 'Web appearance';

  @override
  String get pluginsNamespaceWebChat => 'Web chat';

  @override
  String get pluginsNamespaceWebInput => 'Web input';

  @override
  String get pluginsNamespaceWebSettings => 'Web settings';

  @override
  String get pluginsNamespaceWebGeneral => 'Web general';

  @override
  String get pluginsNamespaceAutoReview => 'Auto review';

  @override
  String get pluginsNamespaceAgentTeam => 'Agent team';

  @override
  String get pluginsNamespaceVoiceInput => 'Voice input';

  @override
  String get pluginsOfficialPlugin => 'Official plugin';

  @override
  String get pluginsLocalUnshareable => 'Installed locally, can’t share';

  @override
  String pluginsIncludesPresets(String names) {
    return 'Includes presets “$names”';
  }

  @override
  String get pluginsSecretsUnshareable => 'Contains secrets, can’t share';

  @override
  String pluginsLineCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count lines', one: '1 line');
    return '$_temp0';
  }

  @override
  String get pluginsEmptyValue => 'Empty';

  @override
  String get pluginsOnValue => 'On';

  @override
  String get pluginsOffValue => 'Off';

  @override
  String get pluginsOfficialUnavailable => 'This host doesn’t have this official plugin';

  @override
  String get pluginsEnabled => 'Enabled';

  @override
  String get pluginsVersionMismatch => 'Version differs from the shared version';

  @override
  String get pluginsCurrentVersion => 'Current version';

  @override
  String get pluginsNewVersion => 'New version';

  @override
  String pluginsAddedWith(String title) {
    return 'Added with “$title”';
  }

  @override
  String pluginsApplyAfterInstall(String detail) {
    return 'Apply after installing plugins · $detail';
  }

  @override
  String get pluginsSettingsReadFailed => 'Couldn’t read this host’s settings';

  @override
  String get pluginsSettingUnavailable => 'This host doesn’t have this setting';

  @override
  String get pluginsSettingsReadOnly => 'This host’s settings are read-only';

  @override
  String get pluginsImportLocal => 'Import from local file';

  @override
  String pluginsImportLocalConfirm(String name, String version) {
    return 'Package: $name · Version: $version\n\nCode runs in this phone’s local engine. Only install packages you trust.';
  }

  @override
  String get pluginsImportLocalInvalid => 'Choose a .tgz DSH plugin built with npm pack.';

  @override
  String get pluginsImportLocalTooLarge => 'Package too large: max 32 MB compressed, 128 MB unpacked.';

  @override
  String get pluginsImportLocalReadFailed => 'Couldn’t read or save the package. Pick the file again.';

  @override
  String get pluginsImportLocalOnly => 'Can only import to this phone';

  @override
  String get pluginsReplaceSkill => 'Replace skill with the same name';

  @override
  String get pluginsReplaceContent => 'Replace existing content';

  @override
  String get pluginsSafeModeInstallBlocked => 'Can’t install plugins in Safe mode';

  @override
  String get pluginsHostInstallBlocked => 'Can’t install plugins on this host from here';

  @override
  String get pluginsInstallFailed => 'Installation failed';

  @override
  String get pluginsAfterRestart => 'Takes effect after restart';

  @override
  String get pluginsPhoneSkillNotCarried =>
      'Files imported. Phone skills don’t carry over; this phone has to learn it again';

  @override
  String get pluginsSettingsChanged => 'Settings just changed';

  @override
  String get pluginsWriteFailed => 'Couldn’t write';

  @override
  String get pluginsHostUnreachable => 'Can’t reach the host';

  @override
  String get pluginsFileWriteFailed => 'Couldn’t write the file';

  @override
  String get pluginsProfileTitle => 'DSH Go settings';

  @override
  String get pluginsGistTokenInvalid => 'GitHub token is invalid or lacks Gist permission';

  @override
  String pluginsGistCreateHttpFailed(int status) {
    return 'Couldn’t create Gist (HTTP $status)';
  }

  @override
  String get pluginsGistCreateFailed => 'Couldn’t create Gist';

  @override
  String get pluginsGitHubUnreachable => 'Can’t reach GitHub';

  @override
  String get pluginsGitHubTimeout => 'Connection to GitHub timed out';

  @override
  String get pluginsGistNotFound => 'Gist not found';

  @override
  String get pluginsGistNoProfile => 'This Gist has no settings to import';

  @override
  String get pluginsGistReadFailed => 'Couldn’t read Gist';

  @override
  String get pluginsListReadFailed => 'Couldn’t read the plugin list';

  @override
  String get pluginsReadingPlugins => 'Reading plugins…';

  @override
  String get pluginsDshOfficial => 'DSH official';

  @override
  String get pluginsOfficialToggleOnly =>
      'Official components can only be toggled, and apply to all chats on this host';

  @override
  String get pluginsOfficial => 'Official';

  @override
  String get pluginsNoThirdParty => 'No third-party plugins yet';

  @override
  String get pluginsPluginsDescription => 'Add tools, memory, and models to DSH';

  @override
  String get pluginsBrowseMarket => 'Browse plugins';

  @override
  String get pluginsLoading => 'Loading';

  @override
  String get pluginsIslandClosed => 'Plugin interface closed';

  @override
  String get pluginsReopen => 'Reopen';

  @override
  String pluginsOpenBrowserHost(String host) {
    return 'Open $host in your browser?';
  }

  @override
  String get pluginsSearch => 'Search plugins';

  @override
  String get pluginsMarketLoading => 'Loading plugin directory…';

  @override
  String get pluginsMarketLoadFailed => 'Couldn’t open the plugin directory';

  @override
  String get pluginsMarketInvalid => 'Invalid directory format';

  @override
  String get pluginsAll => 'All';

  @override
  String pluginsMarketCount(int count, String source) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count plugins', one: '1 plugin');
    return '$_temp0 · from $source';
  }

  @override
  String get pluginsHideWeb => 'Hide Web plugins';

  @override
  String pluginsShowWebCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Show $count Web plugins',
      one: 'Show 1 Web plugin',
    );
    return '$_temp0';
  }

  @override
  String get pluginsNoCategoryPlugins => 'No plugins in this category';

  @override
  String pluginsNoSearchResults(String query) {
    return 'No results for “$query”';
  }

  @override
  String pluginsFailureDetails(String title) {
    return '$title · Tap to view';
  }

  @override
  String get pluginsFeatured => 'Recommended';

  @override
  String pluginsInstalledRemoteRestart(String name, String host) {
    return 'Installed “$name”. Restart DSH on $host to apply.';
  }

  @override
  String pluginsInstalledNamed(String name) {
    return 'Installed “$name”';
  }

  @override
  String get pluginsInstallCancelled => 'Installation cancelled';

  @override
  String pluginsInstallFailureNamed(String name, String reason) {
    return '“$name” $reason';
  }

  @override
  String get pluginsRestartRequired => 'Engine restart needed';

  @override
  String pluginsRestartExplanation(String name) {
    return 'Restart the engine to apply “$name”. Any active reply will stop.';
  }

  @override
  String get pluginsRestartEngine => 'Restart engine';

  @override
  String get pluginsAllowBuildScripts => 'Allow build scripts?';

  @override
  String get pluginsBuildScriptPackages => 'These packages run scripts during installation:';

  @override
  String pluginsBuildScriptWarning(String host) {
    return 'Scripts run with DSH’s permissions on $host and can read/write files or access the network.\n\nAllow only if you trust this plugin.';
  }

  @override
  String get pluginsThisDevice => 'This device';

  @override
  String get pluginsAllowRetry => 'Allow and retry';

  @override
  String pluginsUpdateNamed(String name) {
    return 'Update “$name”?';
  }

  @override
  String pluginsUninstallNamed(String title) {
    return 'Uninstall “$title”?';
  }

  @override
  String pluginsUninstallExplanation(String host) {
    return 'Removes the plugin from $host. Its data and settings stay.';
  }

  @override
  String get pluginsThisHost => 'This host';

  @override
  String get pluginsUninstall => 'Uninstall';

  @override
  String pluginsUninstalledNamed(String title) {
    return 'Uninstalled “$title”';
  }

  @override
  String get pluginsRestartNow => 'Restart now';

  @override
  String get pluginsUninstallFailed => 'Couldn’t uninstall';

  @override
  String get pluginsThatComputer => 'That computer';

  @override
  String get pluginsCommandAfterInstall => 'After installing, restart DSH on that computer, then refresh here';

  @override
  String get pluginsError => 'Error';

  @override
  String get pluginsInventoryTitle => 'Plugin inventory';

  @override
  String get pluginsGlobalPlugins => 'Global plugins';

  @override
  String get pluginsAgentPresets => 'Agent presets';

  @override
  String get pluginsInventoryReadFailed => 'Couldn’t read the plugin inventory';

  @override
  String pluginsComponentCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count components', one: '1 component');
    return '$_temp0';
  }

  @override
  String pluginsEnabledCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count enabled', one: '1 enabled');
    return '$_temp0';
  }

  @override
  String pluginsErrorCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count errors', one: '1 error');
    return '$_temp0';
  }

  @override
  String get pluginsNoPlugins => 'No plugins';

  @override
  String get pluginsNoMatchingPlugins => 'No matching plugins';

  @override
  String get pluginsPresetLoadFailed => 'Couldn’t load this preset';

  @override
  String get pluginsPresetNoPlugins => 'This preset has no plugins';

  @override
  String get pluginsStandard => 'Standard';

  @override
  String get pluginsMinimal => 'Minimal';

  @override
  String pluginsDefaultPresetName(String name) {
    return '$name (default)';
  }

  @override
  String get pluginsSystemComponents => 'System components';

  @override
  String pluginsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count items', one: '1 item');
    return '$_temp0';
  }

  @override
  String get pluginsSource => 'Source';

  @override
  String get pluginsDisableCondition => 'Disabled when';

  @override
  String get pluginsProvidedByPreset => 'Provided by preset';

  @override
  String get pluginsDetailsTitle => 'Plugin details';

  @override
  String pluginsPackageInfoError(String error) {
    return 'Invalid package info: $error';
  }

  @override
  String get pluginsInstalling => 'Installing';

  @override
  String get pluginsGet => 'Get';

  @override
  String get pluginsLoadingCannotCancel => 'Loading the plugin. This step can’t be cancelled.';

  @override
  String get pluginsInstallDuration => 'Takes a minute or two. You can leave this page.';

  @override
  String get pluginsViewInstallLogs => 'View install logs';

  @override
  String get pluginsViewDetails => 'View details';

  @override
  String get pluginsCopyCommand => 'Copy command';

  @override
  String get pluginsCommandCopied => 'Command copied';

  @override
  String get pluginsMissingFiles => 'Plugin files are missing. Reinstall to fix.';

  @override
  String get pluginsNotDshPlugin => 'Not a DSH plugin, can’t load';

  @override
  String get pluginsIncompatible => 'Incompatible with this DSH version, not loaded';

  @override
  String pluginsRequiresDshVersion(String requiredVersion, String currentVersion) {
    return 'Requires DSH $requiredVersion, currently $currentVersion, not loaded';
  }

  @override
  String pluginsLoadFailure(String reason) {
    return 'Couldn’t load: $reason';
  }

  @override
  String get pluginsUnknownReason => 'Unknown reason';

  @override
  String pluginsBundleProblem(String reason) {
    return 'Problem: $reason';
  }

  @override
  String pluginsRefreshFailure(String reason) {
    return 'Couldn’t refresh: $reason';
  }

  @override
  String get pluginsTitle => 'Plugins';

  @override
  String get pluginsRefresh => 'Refresh';

  @override
  String get pluginsMarketTitle => 'Plugin market';

  @override
  String get pluginsConnectToManage => 'Connect to the engine to manage plugins';

  @override
  String get pluginsSafeModeOperationsBlocked => 'Can’t install or uninstall plugins in Safe mode';

  @override
  String pluginsRelayToggleOnly(String host) {
    return '$host · Relay only supports turning plugins on or off. Install on that computer.';
  }

  @override
  String get pluginsInstallThisPhone => 'Install to: This phone';

  @override
  String pluginsInstallHost(String host) {
    return 'Install to: $host';
  }

  @override
  String get pluginsOfflineDescription =>
      'Installed plugins appear when the engine is running. You can browse the market now.';

  @override
  String get pluginsIconChanged => 'Icon selected. Return to your home screen to see the change.';

  @override
  String get pluginsIconChangeFailed => 'Couldn’t change the icon. Try again later.';

  @override
  String get pluginsTheme => 'Theme';

  @override
  String get pluginsAppearance => 'Appearance';

  @override
  String get pluginsColors => 'Colors';

  @override
  String get pluginsFeatureIcons => 'Feature icons';

  @override
  String get pluginsAppIcon => 'App icon';

  @override
  String get pluginsPet => 'Pet';

  @override
  String get pluginsCustomColor => 'Custom';

  @override
  String pluginsColorLabel(String label) {
    return 'Color: $label';
  }

  @override
  String get pluginsCoral => 'Coral';

  @override
  String get pluginsRouge => 'Rouge';

  @override
  String get pluginsOchre => 'Ochre';

  @override
  String get pluginsMoss => 'Moss';

  @override
  String get pluginsLake => 'Lake';

  @override
  String get pluginsIndigo => 'Indigo';

  @override
  String get pluginsHue => 'Hue';

  @override
  String get pluginsWallpaper => 'Wallpaper';

  @override
  String get pluginsFollowWallpaper => 'Use wallpaper colors';

  @override
  String get pluginsAllowHighPower => 'Allow high background power usage';

  @override
  String pluginsVivoBatteryPath(String app) {
    return 'Battery › Background power consumption management › $app';
  }

  @override
  String get pluginsXiaomiBatterySetting => 'Battery saver: No restrictions';

  @override
  String pluginsXiaomiBatteryPath(String app) {
    return 'Manage apps › $app › Battery saver';
  }

  @override
  String get pluginsHuaweiBatterySetting => 'Allow background activity';

  @override
  String pluginsHuaweiBatteryPath(String app) {
    return 'Battery › App launch › $app';
  }

  @override
  String get pluginsOppoBatterySetting => 'Allow background activity';

  @override
  String pluginsOppoBatteryPath(String app) {
    return 'Battery › App battery management › $app';
  }

  @override
  String get pluginsSamsungBatterySetting => 'Battery: Unrestricted';

  @override
  String pluginsSamsungBatteryPath(String app) {
    return 'Apps › $app › Battery';
  }

  @override
  String get pluginsVivoBatteryStep => 'Turn on “Allow high background power usage”';

  @override
  String pluginsXiaomiBatteryFullPath(String app) {
    return 'App settings › Manage apps › $app › Battery saver › No restrictions';
  }

  @override
  String get pluginsXiaomiAutostart => 'Turn on “Autostart” on the same page';

  @override
  String get pluginsHuaweiBatteryStep => 'Turn off “Manage automatically” and turn on “Allow background activity”';

  @override
  String get pluginsOppoBatteryStep => 'Turn on “Allow background activity”';

  @override
  String get pluginsSamsungBatteryStep => 'Select “Unrestricted”';

  @override
  String get pluginsBackgroundTitle => 'Background running';

  @override
  String get pluginsBackgroundDescription => 'Let chats finish in the background';

  @override
  String get pluginsSystem => 'System';

  @override
  String get pluginsSystemBatteryOptimization => 'System battery optimization';

  @override
  String get pluginsTurnedOff => 'Off';

  @override
  String get pluginsNotTurnedOff => 'On';

  @override
  String get pluginsStayOnline => 'Stay online';

  @override
  String get pluginsKeepEngineNotification => 'Keep the “Engine running” notification';

  @override
  String pluginsLockInRecents(String app) {
    return 'Lock $app in recent apps';
  }

  @override
  String get pluginsPhoneBrands => 'Phone brands';

  @override
  String get pluginsOtherBrands => 'Other brands';

  @override
  String pluginsConnectedHost(String host) {
    return 'Connected ($host)';
  }

  @override
  String pluginsConnectionError(String error) {
    return 'Couldn’t connect: $error';
  }

  @override
  String get pluginsConnecting => 'Connecting';

  @override
  String get pluginsDiagnosticsCopied => 'Diagnostics copied';

  @override
  String get pluginsDiagnostics => 'Diagnostics';

  @override
  String get pluginsDiagnosticsDescription => 'Include with bug reports. No API keys or tokens.';

  @override
  String get pluginsRuntime => 'Runtime';

  @override
  String get pluginsArchitecture => 'Architecture';

  @override
  String get pluginsBundledVersion => 'Bundled version';

  @override
  String get pluginsInstalledVersion => 'Installed version';

  @override
  String get pluginsErrorLabel => 'Error';

  @override
  String get pluginsConnection => 'Connection';

  @override
  String get pluginsAddress => 'Address';

  @override
  String get pluginsClient => 'Client';

  @override
  String get pluginsConfigured => 'Set';

  @override
  String get pluginsExport => 'Export';

  @override
  String get pluginsCopyDiagnostics => 'Copy diagnostics';

  @override
  String get pluginsDiagnosticsContents => 'Versions and connection status only';

  @override
  String get pluginsNotificationsPartlyBlocked => 'Some blocked by system';

  @override
  String get pluginsNotificationsBlocked => 'Blocked by system';

  @override
  String get pluginsTurnedOn => 'On';

  @override
  String get pluginsNotifications => 'Notifications';

  @override
  String get pluginsNotificationSettingsFailed =>
      'Couldn’t open system settings. Enable notifications in Settings › Apps › DSH Go › Notifications.';

  @override
  String get pluginsSystemNotificationsOff => 'System notifications are off';

  @override
  String get pluginsBackgroundNoAlerts => 'No alerts while in the background';

  @override
  String get pluginsApprovalNotificationsOff => '“Needs approval” notifications are off';

  @override
  String get pluginsBackgroundNoApprovalAlerts => 'No approval alerts while in the background';

  @override
  String get pluginsDoneNotificationsOff => '“Turn ended” notifications are off';

  @override
  String get pluginsBackgroundNoDoneAlerts => 'No completion or error alerts while in the background';

  @override
  String get pluginsFailedNotificationsOff => '“Turn failed” notifications are off';

  @override
  String get pluginsBackgroundNoFailedAlerts => 'No error alerts while in the background';

  @override
  String get pluginsSendTestNotification => 'Send test notification';

  @override
  String get pluginsSendTestNotificationSubtitle => 'Check sound, banners, and lock screen alerts';

  @override
  String get pluginsSendTestAction => 'Send';

  @override
  String get pluginsTestNotificationTitle => 'Test notification';

  @override
  String get pluginsTestNotificationBody => 'Notifications, sound, and banners are working';

  @override
  String get pluginsTestNotificationPublic => 'DSH notification test';

  @override
  String get pluginsTestNotificationSent => 'Test notification sent';

  @override
  String get pluginsTestNotificationBlocked => 'System notifications are off — couldn’t show the test notification';

  @override
  String get pluginsTurnOn => 'Turn on';

  @override
  String get pluginsNotificationsDescription => 'Get alerts when chats finish or need input';

  @override
  String get pluginsAllowNotifications => 'Allow notifications';

  @override
  String get pluginsNotificationsAndBanners => 'System notifications and top banners';

  @override
  String get pluginsAlerts => 'Alerts';

  @override
  String get pluginsRemoteAlertsRequirement => 'Remote host alerts need the app running and connected';

  @override
  String get pluginsTurnComplete => 'Turn complete';

  @override
  String get pluginsReplyPreview => 'Include the start of the reply';

  @override
  String get pluginsErrorOrStopped => 'Error or stopped';

  @override
  String get pluginsErrorOrStoppedDescription => 'Request failed, engine restarted, or stopped';

  @override
  String get pluginsApprovalDescription => 'Approval needed to run commands, edit files, and more';

  @override
  String get pluginsQuestions => 'Questions for you';

  @override
  String get pluginsQuestionsDescription => 'AI needs your answer';

  @override
  String get pluginsSystemSettings => 'System settings';

  @override
  String get pluginsLockScreenPrivacy => 'Chat content stays hidden on the lock screen';

  @override
  String get pluginsSoundBannerLockScreen => 'Sound, banners, and lock screen';

  @override
  String get pluginsEnableFloatingNotifications => 'Turn on “Floating notifications” if banners don’t appear';

  @override
  String get pluginsPersonalPreferences => 'Personal preferences';

  @override
  String get pluginsPreferencesDescription => 'New chats will follow these instructions';

  @override
  String get pluginsPreferencesHint => 'For example: Reply in Chinese. I mainly write Flutter.';

  @override
  String get pluginsSaving => 'Saving';

  @override
  String get pluginsShareLink => 'Share link';

  @override
  String get pluginsInstallPlugin => 'Install plugin';

  @override
  String get pluginsImportProfile => 'Import settings';

  @override
  String get pluginsImportTo => 'Import to';

  @override
  String get pluginsInstallTo => 'Install to';

  @override
  String get pluginsVerification => 'Verification';

  @override
  String get pluginsSize => 'Size';

  @override
  String get pluginsVerified => 'Verified';

  @override
  String get pluginsVerificationMismatch => 'Verification mismatch';

  @override
  String get pluginsCannotVerify => 'Can’t verify';

  @override
  String get pluginsVerifying => 'Verifying';

  @override
  String get pluginsPresets => 'Presets';

  @override
  String get pluginsSkills => 'Skills';

  @override
  String get pluginsAdded => 'Added';

  @override
  String get pluginsModified => 'Modified';

  @override
  String get pluginsNoChanges => 'No changes needed';

  @override
  String get pluginsUnavailable => 'Unavailable';

  @override
  String get pluginsHostProfileReadFailed => 'Couldn’t read this host’s settings';

  @override
  String get pluginsAlreadyMatches => 'This host already matches';

  @override
  String get pluginsUnsuccessful => 'Failed';

  @override
  String get pluginsSkipped => 'Skipped';

  @override
  String get pluginsView => 'Inspect';

  @override
  String get pluginsImport => 'Import';

  @override
  String get pluginsHostPluginsReadFailed => 'Couldn’t read this host’s plugins';

  @override
  String pluginsUpdateTo(String version) {
    return 'Update to $version';
  }

  @override
  String pluginsImportCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Import $count items',
      one: 'Import 1 item',
    );
    return '$_temp0';
  }

  @override
  String get pluginsImporting => 'Importing';

  @override
  String get pluginsInstallingActive => 'Installing';

  @override
  String pluginsImportFailedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items failed',
      one: '1 item failed',
    );
    return '$_temp0';
  }

  @override
  String get pluginsCouldNotInstall => 'Couldn’t install';

  @override
  String get pluginsEngineRestartToApply => 'Restart the engine to apply';

  @override
  String pluginsRemoteRestartToApply(String host) {
    return 'Restart DSH on $host to apply';
  }

  @override
  String pluginsImportedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Imported $count items',
      one: 'Imported 1 item',
    );
    return '$_temp0';
  }

  @override
  String get pluginsLocalPluginUnshareable => 'Locally installed plugins can’t be shared';

  @override
  String get pluginsSharePlugin => 'Share plugin';

  @override
  String pluginsPluginCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count plugins', one: '1 plugin');
    return '$_temp0';
  }

  @override
  String pluginsSettingsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count settings', one: '1 setting');
    return '$_temp0';
  }

  @override
  String pluginsPresetCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count presets', one: '1 preset');
    return '$_temp0';
  }

  @override
  String pluginsSkillCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count skills', one: '1 skill');
    return '$_temp0';
  }

  @override
  String get pluginsNothingSelected => 'Nothing selected';

  @override
  String get pluginsNext => 'Next';

  @override
  String get pluginsNothingToShare => 'Nothing to share';

  @override
  String get pluginsProfileReadFailed => 'Couldn’t read settings';

  @override
  String get pluginsShareProfile => 'Share configuration';

  @override
  String pluginsFileCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count files', one: '1 file');
    return '$_temp0';
  }

  @override
  String get pluginsShareNeedsUpdate => 'Update the app to open this';

  @override
  String get pluginsShareUnusable => 'This share code can’t be used';

  @override
  String get pluginsShareDamaged => 'This share code is incomplete or damaged';

  @override
  String get pluginsShareFileReadFailed => 'Couldn’t read this file';

  @override
  String get pluginsShareOpenFailed => 'Couldn’t open this share code';

  @override
  String get pluginsPluginShareTitle => 'DSH Go plugin';

  @override
  String get pluginsShareSheetOpenFailed => 'Couldn’t open sharing';

  @override
  String get pluginsSavePermissionDenied => 'Couldn’t save without storage permission';

  @override
  String get pluginsQrCode => 'QR code';

  @override
  String get pluginsSaveAsFile => 'Save as file';

  @override
  String get pluginsGistLinkReady => 'Gist link created';

  @override
  String get pluginsTooLargeShareFile => 'Too much content. Share as a file.';

  @override
  String get pluginsGenerateLink => 'Create link';

  @override
  String get pluginsGitHubToken => 'GitHub token';

  @override
  String get pluginsGistPermissionNeeded => 'Gist permission required';

  @override
  String get pluginsGenerateGistLink => 'Create Gist link';

  @override
  String get pluginsShareQrCode => 'Share code QR code';

  @override
  String pluginsUpdateCurrentWarning(String to) {
    return 'Uninstalls the current version before installing $to.\n\nIf it fails, the plugin will be removed and must be reinstalled.';
  }

  @override
  String pluginsUpdateVersionWarning(String from, String to) {
    return 'Uninstalls $from before installing $to.\n\nIf it fails, the plugin will be removed and must be reinstalled.';
  }

  @override
  String pluginsUninstalledRestartLocal(String title) {
    return 'Uninstalled “$title”. Restart the engine to finish removing it.';
  }

  @override
  String pluginsUninstalledRestartRemote(String title, String host) {
    return 'Uninstalled “$title”. Restart DSH on $host to finish removing it.';
  }

  @override
  String get pluginsEnableFailed => 'Couldn’t enable';

  @override
  String get pluginsDisableFailed => 'Couldn’t disable';

  @override
  String get pluginsEnabledRestartLocal => 'Enabled. Restart the engine to apply.';

  @override
  String pluginsEnabledRestartRemote(String host) {
    return 'Enabled. Restart DSH on $host to apply.';
  }

  @override
  String get pluginsDisabledRestartLocal => 'Disabled. Restart the engine to apply.';

  @override
  String pluginsDisabledRestartRemote(String host) {
    return 'Disabled. Restart DSH on $host to apply.';
  }

  @override
  String pluginsRelayCommandInstruction(String host) {
    return 'Over DSH Remote relay, plugins can only be toggled. Run this in a terminal on $host:';
  }

  @override
  String get pluginsPermissionLocalThirdParty =>
      'Runs with DSH’s permissions outside the workspace sandbox: can read/write files, run commands, and access API keys and granted phone storage.\nThird-party plugin — not reviewed by DSH.';

  @override
  String get pluginsPermissionLocalTrusted =>
      'Runs with DSH’s permissions outside the workspace sandbox: can read/write files, run commands, and access API keys and granted phone storage.\nOnly install plugins you trust.';

  @override
  String get pluginsPermissionRemoteThirdParty =>
      'Runs with DSH’s permissions outside the workspace sandbox: can read/write files, run commands, and access API keys.\nThird-party plugin — not reviewed by DSH.';

  @override
  String get pluginsPermissionRemoteTrusted =>
      'Runs with DSH’s permissions outside the workspace sandbox: can read/write files, run commands, and access API keys.\nOnly install plugins you trust.';

  @override
  String pluginsSelectedQrCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items selected',
      one: '1 item selected',
    );
    return '$_temp0 · QR code available';
  }

  @override
  String pluginsSelectedFileCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items selected',
      one: '1 item selected',
    );
    return '$_temp0 · Share as a file';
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
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count items', one: '1 item');
    return '$shown and more · $_temp0';
  }

  @override
  String get pluginsLoadStatus => 'Load status';

  @override
  String get pluginsLoadPartial => 'Partly active';

  @override
  String get pluginsLoadFailed => 'Load failed';

  @override
  String get pluginsLoadNotReady => 'Not ready';

  @override
  String get pluginsLoadMetadata => 'Metadata diagnostics';

  @override
  String pluginsLoadRunningCount(int running, int total) {
    return '$running of $total components running';
  }

  @override
  String get pluginsLoadUnreported => 'Not reported';

  @override
  String get pluginsLoadNoRuntimeDetail => 'The host did not return the runtime error details. Check its engine logs.';

  @override
  String get pluginsLoadRemoteLogs => 'Check the engine logs on this host.';

  @override
  String get pluginsWorkshopSection => 'Workshop items';

  @override
  String pluginsWorkshopCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count workshop items',
      one: '1 workshop item',
    );
    return '$_temp0';
  }

  @override
  String get pluginsWorkshopNotFound => 'Not found in Workshop';

  @override
  String get pluginsWorkshopUnavailable => 'Not available from Workshop';

  @override
  String get pluginsWorkshopNeedHostForPlugins => 'Connect a host that can install plugins';

  @override
  String get pluginsWorkshopShareTitle => 'Share setup';

  @override
  String get pluginsWorkshopShareDefaultName => 'My setup';

  @override
  String get pluginsWorkshopShareNameHint => 'Setup name (optional)';

  @override
  String get pluginsWorkshopKindPet => 'Pixel pet';

  @override
  String get pluginsWorkshopKindCompanion => 'Companion';

  @override
  String get pluginsWorkshopKindTheme => 'Theme';

  @override
  String get pluginsWorkshopInstallFailed => 'Couldn’t install from Workshop';

  @override
  String get connectorsTitle => 'Connectors & MCP';

  @override
  String get connectorsEntrySubtitle => 'Connector accounts and the Host\'s MCP servers';

  @override
  String get connectorsHint =>
      'Official connectors such as Feishu and DingTalk, and the MCP servers the host runs. Open a connector to sign in to its account.';

  @override
  String get connectorsAccounts => 'Accounts';

  @override
  String get connectorsServers => 'MCP servers';

  @override
  String get connectorsEmpty => 'No connectors or MCP servers yet';

  @override
  String get connectorsEmptyHint =>
      'Switch on an official connector such as Feishu, DingTalk or Notion in plugins, or add an MCP server in the host’s config';

  @override
  String get connectorsFailed => 'That didn’t work. Try again';

  @override
  String get connectorsActions => 'More actions';

  @override
  String get connectorsProbe => 'Test connection';

  @override
  String get connectorsRestart => 'Restart';

  @override
  String get connectorsStateConnected => 'Connected';

  @override
  String get connectorsStateConnecting => 'Connecting';

  @override
  String get connectorsStateAuthorize => 'Needs authorization';

  @override
  String get connectorsStateFailed => 'Error';

  @override
  String get connectorsStateStopped => 'Stopped';

  @override
  String get connectorsRemoved => 'Removed from config; cleanup not finished';

  @override
  String connectorsProbeOk(int ms) {
    return 'Reached in $ms ms';
  }

  @override
  String get connectorsProbeFailed => 'Couldn’t reach it';

  @override
  String connectorsTools(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count tools', one: '1 tool');
    return '$_temp0';
  }

  @override
  String get connectorsToolsTruncated => 'Too many tools; only some are listed';

  @override
  String connectorsStateTools(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Connected · $count tools',
      one: 'Connected · 1 tool',
    );
    return '$_temp0';
  }

  @override
  String get connectorsStateCredentials => 'Missing credentials';

  @override
  String get plugslotsSurfaceComposerTools => 'Plus panel tools';

  @override
  String get plugslotsSurfaceSessionActions => 'Chat actions';

  @override
  String get plugslotsSurfaceTurnNote => 'Turn notes';

  @override
  String get plugslotsSurfaceComposerActions => 'Composer buttons';

  @override
  String get plugslotsSurfaceMessageActions => 'Message menu';

  @override
  String get plugslotsSurfaceComposerStrip => 'Status line';

  @override
  String get plugslotsSurfacePanel => 'Panels';

  @override
  String get plugslotsNativeUi => 'Native UI';

  @override
  String plugslotsIssueCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count problems', one: '1 problem');
    return '$_temp0';
  }

  @override
  String get plugslotsAllGood => 'No problems';

  @override
  String plugslotsViewSize(String size) {
    return 'View $size';
  }

  @override
  String plugslotsInvokeMs(int ms) {
    return '$ms ms';
  }

  @override
  String get plugslotsLastView => 'Last view';

  @override
  String get plugslotsLastInvoke => 'Last response';

  @override
  String get plugslotsProblems => 'Problems';

  @override
  String get plugslotsNoProblems => 'No problems';

  @override
  String plugslotsWantsDraft(String plugin) {
    return '$plugin wants to read your draft';
  }

  @override
  String plugslotsWantsClipboard(String plugin) {
    return '$plugin wants to read your clipboard';
  }

  @override
  String plugslotsWantsBoth(String plugin) {
    return '$plugin wants to read your draft and clipboard';
  }

  @override
  String get plugslotsWantsWhen => 'Only when you tap it';

  @override
  String get plugslotsAllow => 'Allow';

  @override
  String plugslotsNoResponse(String plugin) {
    return '$plugin didn\'t respond';
  }

  @override
  String plugslotsFailed(String plugin) {
    return '$plugin ran into a problem';
  }

  @override
  String get plugslotsNeedsChat => 'Open a chat first';

  @override
  String plugslotsFromPlugin(String plugin) {
    return 'From $plugin';
  }

  @override
  String get plugslotsPanelOffline => 'Can\'t reach the plugin';

  @override
  String plugslotsIssueTooMany(int max) {
    return 'Up to $max; the rest are hidden';
  }

  @override
  String plugslotsIssueTrimmed(int max) {
    return 'Over $max characters; shortened';
  }

  @override
  String plugslotsIssueNeedsApp(String version) {
    return 'Needs DSH Go $version or later';
  }

  @override
  String get plugslotsIssueNewerProtocol => 'Needs a newer app';

  @override
  String get plugslotsIssueUnknownIcon => 'Unknown icon; using the default';

  @override
  String plugslotsIssueUnknownEffect(String name) {
    return 'Unsupported effect \"$name\"';
  }

  @override
  String get plugslotsIssueLate => 'Came back more than 3 s after the tap; ignored';

  @override
  String get plugslotsIssueHttps => 'Only https links';

  @override
  String plugslotsIssueUnknownPage(String page) {
    return 'No page called \"$page\"';
  }

  @override
  String get plugslotsIssueThrottled => 'Notices too frequent; skipped';

  @override
  String plugslotsIssueInvoke(String message) {
    return 'Call failed: $message';
  }

  @override
  String plugslotsIssueStream(String message) {
    return 'Data failed: $message';
  }

  @override
  String get plugslotsIssueMissing => 'Missing a required field';

  @override
  String get plugslotsIssueDuplicate => 'Duplicate id; skipped';

  @override
  String get plugslotsIssueNoPlacement => 'Nowhere to show it';

  @override
  String plugslotsWantsMessage(String plugin) {
    return '$plugin wants to read this reply';
  }

  @override
  String get plugslotsCodeInvalidManifest => 'The declaration is invalid; native parts are off';

  @override
  String get plugslotsCodeInvalidField => 'Wrong format; skipped';

  @override
  String get plugslotsCodeUnknownField => 'Unknown field; ignored';

  @override
  String get plugslotsCodeUnknownSurface => 'Not supported here yet; ignored';

  @override
  String get plugslotsCodeTooMany => 'Too many; the extras are hidden';

  @override
  String get plugslotsCodeTooLong => 'Too long; shortened';

  @override
  String get plugslotsCodeNoHandler => 'Not handled by the plugin yet; hidden';

  @override
  String get plugslotsCodeUndeclared => 'Registered but not declared; ignored';

  @override
  String get plugslotsCodeViewFile => 'Couldn\'t read the view file';

  @override
  String get plugslotsCodeBadEffect => 'Malformed action; skipped';

  @override
  String plugslotsCodeViolation(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count times', one: 'once');
    return 'Failed $_temp0';
  }

  @override
  String get plugslotsCodeDegraded => 'Too many errors; off until the next start';

  @override
  String get plugslotsCodeTimeout => 'The plugin didn\'t answer in time';

  @override
  String get plugslotsCodeRateLimited => 'Tapped too fast';

  @override
  String get plugslotsCodeNotFound => 'The plugin is off or missing';

  @override
  String get plugslotsCodePluginError => 'The plugin failed';

  @override
  String get plugslotsCodeInvalidView => 'The view is invalid';

  @override
  String get plugslotsCodeLimit => 'Too many subscriptions';

  @override
  String get plugslotsCodeOther => 'Other problem';

  @override
  String get plugslotsCodeUnknownEffect => 'Unsupported action; skipped';

  @override
  String get plugslotsNotDone => 'Didn\'t finish';

  @override
  String get plugslotsWorking => 'Working';

  @override
  String get plugslotsTapToCancel => 'Tap to cancel';

  @override
  String get plugslotsCodeTooManyPending => 'Two are still running';

  @override
  String get plugslotsCodeNoStream => 'The connection dropped';

  @override
  String plugslotsVoiceAsk(String plugin) {
    return 'Let $plugin hear you speak?';
  }

  @override
  String get plugslotsVoiceWhen =>
      'Reading stops the moment you speak. Your voice is checked on this phone, never saved or sent';

  @override
  String get plugslotsVoiceDeny => 'Don\'t allow';

  @override
  String get plugslotsVoiceSwitch => 'Hear you speak';

  @override
  String get plugslotsPickerUnavailable => 'File selection is unavailable on this device';

  @override
  String get plugslotsPickerBusy => 'Finish the current file selection first';

  @override
  String plugslotsPickerLimit(int count) {
    return 'Up to $count files, 8 MiB each and 16 MiB total';
  }

  @override
  String get plugslotsPickerFailed => 'Could not share the files with this plugin. Try again';

  @override
  String get plugslotsWebPlacesTitle => 'In DSH Web';

  @override
  String get plugslotsPlaceBesideComposer => 'Beside the composer';

  @override
  String get plugslotsPlaceHeader => 'Conversation header';

  @override
  String get plugslotsPlaceMessages => 'In messages';

  @override
  String get plugslotsPlaceOverlay => 'Floating layer';

  @override
  String get plugslotsPlaceSidebar => 'Sidebar';

  @override
  String get plugslotsPlaceRightbar => 'Right sidebar';

  @override
  String get plugslotsPlaceFiles => 'File previews';

  @override
  String get plugslotsPlaceSettings => 'Settings';

  @override
  String get plugslotsPlacePlugins => 'Plugins page';

  @override
  String get plugslotsPlaceNewChat => 'New conversation';

  @override
  String get plugslotsPlaceElsewhere => 'Elsewhere';

  @override
  String get plugslotsPlaceUnknown => 'Its web interface';

  @override
  String get plugslotsChatEntry => 'Plugins';

  @override
  String plugslotsChatWebFrom(String names) {
    return 'Web plugins · $names';
  }

  @override
  String get plugViewInvalid => 'Plugin view has an error';

  @override
  String get plugViewEmpty => 'No data yet';

  @override
  String get plugViewImageUnavailable => 'Can’t display image';

  @override
  String get plugViewUnavailableList => 'Can’t display list';

  @override
  String get plugViewUnavailableKeyValue => 'Can’t display details';

  @override
  String get plugViewUnavailableProgress => 'Can’t display progress';

  @override
  String get plugViewUnavailableTable => 'Can’t display table';

  @override
  String get plugViewUnavailableActions => 'Can’t display buttons';

  @override
  String plugViewFrom(String name) {
    return 'From $name';
  }

  @override
  String plugViewUnknownTone(String value) {
    return 'Unknown tone $value, ignored; available: good, warn, bad, info, muted';
  }

  @override
  String plugViewBadActionId(String value) {
    return 'Invalid action id $value; this element isn’t tappable';
  }

  @override
  String plugViewBadAction(String shape) {
    return 'An action must be an id string or $shape; ignored';
  }

  @override
  String plugViewArgsLimit(int limit) {
    String _temp0 = intl.Intl.pluralLogic(limit, locale: localeName, other: '$limit bytes', one: '1 byte');
    return 'Action args exceed $_temp0; ignored';
  }

  @override
  String plugViewUnknownIcon(String value) {
    return 'Unknown icon $value; drawn with the default icon';
  }

  @override
  String plugViewExpectedItems(String shape) {
    return 'Expected an array of $shape';
  }

  @override
  String plugViewSkippedItem(String shape) {
    return 'Expected $shape; item skipped';
  }

  @override
  String get plugViewBadMax => 'max must be a number above 0; using 100';

  @override
  String plugViewColumnLimit(int first, int second) {
    String _temp0 = intl.Intl.pluralLogic(first, locale: localeName, other: '$first columns', one: '1 column');
    return '$_temp0, exceeding the limit of $second';
  }

  @override
  String plugViewFirstColumns(int limit) {
    String _temp0 = intl.Intl.pluralLogic(limit, locale: localeName, other: '$limit columns', one: '1 column');
    return 'Showing only the first $_temp0';
  }

  @override
  String plugViewFirstRows(int limit) {
    String _temp0 = intl.Intl.pluralLogic(limit, locale: localeName, other: '$limit rows', one: '1 row');
    return 'Showing only the first $_temp0';
  }

  @override
  String get plugViewOnePrimary => 'A view has at most one primary button; this one is drawn as plain';

  @override
  String get plugViewBadImageSource =>
      'Images take a plugin asset (asset:<path>, png, jpg, webp or gif) or a data:image/… URL';

  @override
  String get plugViewBadAspect => 'aspect must be a number from 0.25 to 4; ignored';

  @override
  String plugViewImageTooLarge(int limit) {
    String _temp0 = intl.Intl.pluralLogic(limit, locale: localeName, other: '$limit bytes', one: '1 byte');
    return 'data: image exceeds $_temp0';
  }

  @override
  String get plugViewImageDecode => 'Image can’t be decoded (PNG, JPEG, WebP or GIF only)';

  @override
  String get plugViewImagePixels => 'Image exceeds the size limit: 4096 per side, 4 million pixels in total';

  @override
  String plugViewTooDeep(int limit) {
    String _temp0 = intl.Intl.pluralLogic(limit, locale: localeName, other: '$limit levels', one: '1 level');
    return 'JSON nested deeper than $_temp0';
  }

  @override
  String get plugViewV2Content => 'Plugin content';

  @override
  String plugViewVersionFallback(String version) {
    return 'View version $version is not supported; using the compatible view';
  }

  @override
  String plugViewStyleInvalid(String values) {
    return 'Invalid style; expected $values';
  }

  @override
  String get plugViewStyleReserved => 'This appearance is reserved for the app; ignored';

  @override
  String get plugViewStyleContainerOnly => 'This style is only available on stack and row';

  @override
  String get plugViewStyleTextOnly => 'This style is only available on text, metric and callout';

  @override
  String plugViewContrastAdjusted(String mode, String before, String after, String minimum) {
    return '$mode: $before adjusted to $after, contrast at least $minimum:1';
  }

  @override
  String get plugViewRichLimit => 'Rich text exceeds the limit; truncated';

  @override
  String plugViewBadTrend(int max) {
    return 'trend takes 2–$max numbers (nulls allowed); ignored';
  }

  @override
  String plugViewGalleryPicture(int index) {
    return 'Picture $index';
  }

  @override
  String get pullRequestRowTitle => 'PR';

  @override
  String get pullRequestDraft => 'Draft';

  @override
  String get pullRequestMerged => 'Merged';

  @override
  String get pullRequestClosed => 'Closed';

  @override
  String get pullRequestOpen => 'Open';

  @override
  String pullRequestChecksShort(int passed, int total) {
    return 'CI $passed/$total';
  }

  @override
  String get pullRequestConflicts => 'Conflicts';

  @override
  String get pullRequestChangesRequested => 'Changes requested';

  @override
  String get pullRequestApproved => 'Approved';

  @override
  String get pullRequestReviewRequired => 'Review required';

  @override
  String get pullRequestSignInValue => 'Sign in to see';

  @override
  String get pullRequestNoAccessValue => 'No access';

  @override
  String get pullRequestRateLimitedValue => 'GitHub rate limit';

  @override
  String get pullRequestCiFailing => 'Some checks failed';

  @override
  String get pullRequestCiRunning => 'Checks running';

  @override
  String get pullRequestCiPassing => 'All checks passed';

  @override
  String get pullRequestCiCancelled => 'A check was cancelled';

  @override
  String get pullRequestChecks => 'Checks';

  @override
  String pullRequestChecksFailed(int count) {
    return '$count failed';
  }

  @override
  String pullRequestChecksRunning(int count) {
    return '$count running';
  }

  @override
  String pullRequestChecksPassed(int count) {
    return '$count passed';
  }

  @override
  String pullRequestChecksCancelled(int count) {
    return '$count cancelled';
  }

  @override
  String pullRequestChecksSkipped(int count) {
    return '$count skipped';
  }

  @override
  String get pullRequestChecksNone => 'No checks on this commit';

  @override
  String get pullRequestChecksTruncated => 'Only the first 100 are listed';

  @override
  String pullRequestChecksShowRest(int count) {
    return '$count more';
  }

  @override
  String get pullRequestChecksHideRest => 'Show less';

  @override
  String get pullRequestReview => 'Review';

  @override
  String get pullRequestReviewNone => 'No reviews yet';

  @override
  String get pullRequestReviewWaiting => 'Waiting for review';

  @override
  String get pullRequestMerge => 'Merge';

  @override
  String get pullRequestMergeReady => 'Ready to merge';

  @override
  String get pullRequestMergeConflicts => 'Has conflicts to resolve';

  @override
  String get pullRequestMergeBlocked => 'Blocked by branch protection';

  @override
  String pullRequestMergeBehind(String base) {
    return 'Behind $base';
  }

  @override
  String get pullRequestMergeUnknown => 'GitHub is still checking';

  @override
  String get pullRequestOpenOnGitHub => 'Open on GitHub';

  @override
  String get pullRequestOpenFailed => 'Couldn\'t open the browser';

  @override
  String get pullRequestRefresh => 'Refresh';

  @override
  String get pullRequestStale => 'Can\'t reach GitHub right now. This is what it said last.';

  @override
  String pullRequestRateLimited(String time) {
    return 'Without a sign-in, GitHub allows 60 requests an hour per network; more at $time. Signed in, it’s 5000 an hour.';
  }

  @override
  String pullRequestSignInNeeded(String repo) {
    return '$repo may be private. Sign in to GitHub to see its pull request and checks.';
  }

  @override
  String pullRequestNoAccess(String login, String repo) {
    return 'The GitHub account @$login can\'t see $repo. An organization may need to approve this app on GitHub first, or use an account with access.';
  }

  @override
  String get pullRequestSignIn => 'Sign in to GitHub';

  @override
  String get pullRequestSwitchAccount => 'Use another account';

  @override
  String pullRequestSignedIn(String login) {
    return 'Checked as @$login on GitHub';
  }

  @override
  String get pullRequestAnonymous =>
      'Not signed in to GitHub: public repositories only, and GitHub allows 60 requests an hour per network';

  @override
  String get pullRequestSignOut => 'Sign out';

  @override
  String get pullRequestSignInTitle => 'Sign in to GitHub for PRs';

  @override
  String get pullRequestSignInLead =>
      'Signed in, private repositories\' pull requests and CI show too. GitHub\'s repo scope also allows writing; the app only uses it to read pull requests, checks and reviews. The token stays on this device and only goes to api.github.com. Revoke it any time in GitHub\'s Settings › Applications.';

  @override
  String get readListUpdating => 'Updating · previous results';

  @override
  String get readListOffline => 'Offline · previous results';

  @override
  String get readListFailed => 'Not updated · previous results';

  @override
  String get remoteDshMode => 'Instance management';

  @override
  String get remoteManaged => 'Managed';

  @override
  String get remoteAttachOnly => 'Attach only';

  @override
  String get remoteManagedHelp =>
      'Starts or reuses app-managed DSH. Never auto-replaces a live instance that can’t be reused.';

  @override
  String get remoteAttachOnlyHelp =>
      'Forwards to a fixed port on remote 127.0.0.1 only—never starts, stops, or restarts DSH.';

  @override
  String get remoteDshPort => 'Remote DSH port';

  @override
  String get remoteDshToken => 'DSH launch token';

  @override
  String get remoteDshTokenHelp =>
      'Paste the token from the existing instance’s launch URL. Stored securely on this phone only.';

  @override
  String get remoteAttachWorkingDirectoryHelp =>
      'Existing instances aren’t probed for a home folder. Enter a remote absolute path, or leave blank for DSH’s default.';

  @override
  String get remoteSshCompression => 'SSH compression';

  @override
  String get remoteSshCompressionHelp =>
      'On by default. Enables compression after auth, falling back to uncompressed if unsupported.';

  @override
  String get remoteRestartManaged => 'Restart managed DSH';

  @override
  String get remoteRestartManagedWarning =>
      'Stops and restarts the remote DSH tracked by the app, which may interrupt other clients and active chats.\n\nMake sure no one else is using it first. Regular connection tests never do this.';

  @override
  String get remoteErrSharedInstance =>
      'Managed DSH is running on the host, but its start command differs or its launch log is missing.\n\nIt wasn’t auto-restarted to protect shared use. Check settings, switch to “Attach only”, or choose “Restart managed DSH” in Edit host.';

  @override
  String get remoteErrAttachSettings => 'Enter a valid remote DSH port and launch token';

  @override
  String get remoteDshAttached => 'Connected to existing DSH';

  @override
  String get remoteConnectionSettings => 'Connection settings';

  @override
  String get remoteAutoConnectOnStartup => 'Connect to the last host';

  @override
  String get remoteAutoConnectOnStartupHint => 'When off, start on this phone';

  @override
  String get remoteStepConnect => 'Connect to server';

  @override
  String get remoteStepVerifyHostKey => 'Verify host fingerprint';

  @override
  String get remoteStepStartDsh => 'Start DSH';

  @override
  String get remoteStepTunnel => 'Create tunnel';

  @override
  String get remoteConnecting => 'Connecting';

  @override
  String get remoteConnected => 'Connected';

  @override
  String get remoteReconnecting => 'Reconnecting';

  @override
  String remoteReconnectAttempt(int count) {
    return 'Reconnecting · Attempt $count';
  }

  @override
  String get remoteErrInvalidServer => 'Invalid server address';

  @override
  String get remoteErrEmailPassword => 'Incorrect email or password';

  @override
  String get remoteErrHostNotInAccount => 'This host isn’t in your account';

  @override
  String get remoteHostFallback => 'This host';

  @override
  String get remoteErrHostOffline => 'Host is offline';

  @override
  String remoteErrHostRemoved(String name) {
    return '$name is no longer in your DSH Remote account';
  }

  @override
  String get remoteErrRelaySignInExpired => 'DSH Remote sign-in expired';

  @override
  String get remoteErrIdentityKeyChanged => 'Host identity key has changed';

  @override
  String get remoteErrIdentityUnconfirmed => 'Host identity fingerprint hasn’t been confirmed';

  @override
  String get remoteErrConnectionReplaced => 'Remote connection was replaced';

  @override
  String get remoteErrHostRejected => 'Host declined the connection';

  @override
  String get remoteErrHostNotOwned => 'Host isn’t in your DSH Remote account';

  @override
  String get remoteErrUpdateNeeded => 'Version mismatch. Update DSH Go and the host’s remote plugin';

  @override
  String get remoteErrVersionIncompatible => 'Update DSH or the remote plugin on the host';

  @override
  String get remoteErrSignInTimeout => 'Sign-in timed out';

  @override
  String get remoteSignInCancelled => 'Sign-in cancelled';

  @override
  String get remoteErrBrowserSignInUnsupported => 'Server doesn’t support browser sign-in';

  @override
  String get remoteErrTooManyRequests => 'Too many requests';

  @override
  String get remoteErrHostUnreachable => 'Can’t reach the remote host';

  @override
  String get remoteErrRemoteConnection => 'Couldn’t connect remotely';

  @override
  String get remoteOnline => 'Online';

  @override
  String get remoteOffline => 'Offline';

  @override
  String get remoteUnavailable => 'Unavailable';

  @override
  String get remoteErrHostNotFound => 'Host not found';

  @override
  String get remoteConnectionStopped => 'Remote connection stopped';

  @override
  String remoteBootstrapReusePort(int port) {
    return 'Using running DSH (port $port)';
  }

  @override
  String get remoteBootstrapStarting => 'Starting remote DSH…';

  @override
  String remoteErrCommandNotFound(String command) {
    return '“$command” not found on the host';
  }

  @override
  String get remoteErrDshMissing =>
      'dsh isn’t installed on this host. Install it first, or enter its full path as the start command.';

  @override
  String get remoteStartCommandExample => 'Example start command: ~/.nvm/versions/node/v22.0.0/bin/dsh web';

  @override
  String get remoteErrDshStartTimeout => 'Remote DSH took too long to start';

  @override
  String get remoteErrDshExited => 'Remote DSH exited right after starting';

  @override
  String get remoteErrDshStart => 'Couldn’t start remote DSH';

  @override
  String remoteExitCode(int code) {
    return 'Exit code $code';
  }

  @override
  String get remoteErrNoShell => 'Host has no usable sh. A Windows host needs Git for Windows.';

  @override
  String get remoteErrFingerprintChanged => 'Host fingerprint changed. Disconnected.';

  @override
  String get remoteErrFingerprintUnconfirmed => 'Host fingerprint hasn’t been confirmed';

  @override
  String get remoteHostTrustCancelled => 'Host trust cancelled';

  @override
  String get remoteCheckingDsh => 'Checking remote DSH…';

  @override
  String get remoteErrDshPort => 'Can’t reach the remote DSH port';

  @override
  String get remoteDshReused => 'Using DSH already running on the host';

  @override
  String get remoteDshStarted => 'Started DSH on the host';

  @override
  String get remoteErrDshTokenRejected =>
      'Remote DSH rejected the token and wasn’t auto-restarted. Check the token, or manually restart the managed instance in Edit host.';

  @override
  String get remoteErrDshSignIn => 'Couldn’t sign in to remote DSH';

  @override
  String get remoteErrDshTunnel => 'Couldn’t connect to DSH through the tunnel';

  @override
  String get remoteErrDshSignInExpired => 'Remote DSH sign-in expired';

  @override
  String get remoteErrDshStopped => 'Remote DSH stopped running';

  @override
  String get remoteErrSshDisconnected => 'SSH disconnected';

  @override
  String get remoteErrSshUnresponsive => 'SSH isn’t responding';

  @override
  String remoteRetryCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Retried $count times',
      one: 'Retried once',
    );
    return '$_temp0';
  }

  @override
  String get remoteErrSshNetworkChanged => 'SSH disconnected after a network change';

  @override
  String get remoteErrReadFingerprint => 'Couldn’t read the host fingerprint';

  @override
  String get remoteErrNoFingerprint => 'Server didn’t provide a host fingerprint';

  @override
  String get remoteErrPasswordMissing => 'Enter a password';

  @override
  String remoteErrAddressUnresponsive(String host, int port) {
    return '$host:$port isn’t responding';
  }

  @override
  String get remoteErrPrivateKeyMissing => 'Enter a private key';

  @override
  String get remoteErrKeyNeedsPassword => 'This private key needs a passphrase';

  @override
  String get remoteErrKeyPassword => 'Incorrect private key passphrase';

  @override
  String get remoteErrKeyUnreadable => 'Couldn’t read the private key';

  @override
  String remotePrivateKeyFormats(String error) {
    return 'Supports Ed25519, RSA and ECDSA private keys in OpenSSH and PEM formats.\n$error';
  }

  @override
  String remoteErrAddressRejected(String address) {
    return '$address refused the connection';
  }

  @override
  String remoteErrSshHostNotFound(String host) {
    return 'Host $host not found';
  }

  @override
  String remoteErrSshAddressUnresponsive(String address) {
    return '$address isn’t responding';
  }

  @override
  String get remoteErrUsernamePassword => 'Incorrect username or password';

  @override
  String get remoteErrPrivateKeyRejected => 'Server doesn’t accept this private key';

  @override
  String remoteAuthorizedKeysHelp(String username, String error) {
    return 'Check that the public key is in $username’s ~/.ssh/authorized_keys.\n$error';
  }

  @override
  String get remoteErrFingerprintUntrusted => 'Host fingerprint isn’t trusted';

  @override
  String get remoteErrSshHandshakeTimeout => 'SSH handshake timed out';

  @override
  String get remoteErrSshInterrupted => 'SSH connection interrupted';

  @override
  String get remoteErrSshConnection => 'Couldn’t connect over SSH';

  @override
  String get remoteErrCommandTimeout => 'Remote command timed out';

  @override
  String get remoteHostedErrNetwork => 'Can’t reach the sharing service. Check your connection and try again.';

  @override
  String get remoteHostedErrTooLarge => 'Chat is too large to create a link';

  @override
  String get remoteHostedErrRateLimited => 'Sharing too often. Try again later.';

  @override
  String get remoteHostedErrCreate => 'Couldn’t create link';

  @override
  String get remoteHostedErrUnavailable => 'Sharing service is unavailable. Try again later.';

  @override
  String get remoteHostedErrGone => 'Link expired or was deleted';

  @override
  String get remoteHostedErrForbidden => 'You don’t have permission to delete this link';

  @override
  String get remoteHostedErrBroken => 'Link is incomplete or damaged';

  @override
  String get remoteChat => 'Chat';

  @override
  String get remoteHostedTtlWeek => '7 days';

  @override
  String get remoteHostedTtlMonth => '30 days';

  @override
  String get remoteHostedTtlForever => 'Forever';

  @override
  String get remoteForumSignIn => 'Sign in to Forum';

  @override
  String get remoteForumSignInBenefits => 'Post, reply and like';

  @override
  String get remoteForumFinishSignIn => 'Finish signing in in your browser';

  @override
  String get remoteReopenBrowser => 'Reopen browser';

  @override
  String get remoteForumSettings => 'Forum settings';

  @override
  String get remoteForumAccount => 'Forum account';

  @override
  String get remoteForumTopic => 'Topic';

  @override
  String get remoteForumLikesReceived => 'Likes received';

  @override
  String get remoteForumDaysVisited => 'Days visited';

  @override
  String get remoteForumNotifications => 'Notifications';

  @override
  String remoteForumUnreadCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count unread', one: '1 unread');
    return '$_temp0';
  }

  @override
  String get remoteForumErrAddress => 'Invalid address';

  @override
  String get remoteForumAddress => 'Forum address';

  @override
  String remoteForumDefaultAddress(String host) {
    return 'Default: $host';
  }

  @override
  String get remoteRestoreDefault => 'Restore default';

  @override
  String get remoteForumUploadingImage => 'Uploading image…';

  @override
  String get remoteForumErrUploadImage => 'Couldn’t upload image';

  @override
  String get remoteForumTitleRequired => 'Add a title first';

  @override
  String get remoteForumCategoryRequired => 'Choose a category';

  @override
  String get remoteForumBodyRequired => 'Write something before sending';

  @override
  String remoteForumReplyCaption(String username, String title) {
    return 'Reply to @$username · $title';
  }

  @override
  String get remoteForumNewTopic => 'New topic';

  @override
  String get remoteForumTitle => 'Title';

  @override
  String get remoteForumComposerHint => 'Write something. Markdown supported.';

  @override
  String get remoteForumPublish => 'Publish';

  @override
  String get remoteForumImage => 'Image';

  @override
  String get remoteForumAttachShareCode => 'Attach share code';

  @override
  String get remoteForumPendingApproval => 'Submitted. Visible after approval.';

  @override
  String get remoteForumLatest => 'Latest';

  @override
  String get remoteForumTop => 'Top';

  @override
  String get remoteForumErrOpen => 'Couldn’t open Forum';

  @override
  String get remoteForumNoTopics => 'No topics yet';

  @override
  String get remoteForumPost => 'Post';

  @override
  String get remoteForum => 'Forum';

  @override
  String remoteForumNotificationsUnread(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Notifications, $count unread',
      one: 'Notifications, 1 unread',
    );
    return '$_temp0';
  }

  @override
  String get remoteForumSearch => 'Search';

  @override
  String get remoteForumSearchHint => 'Search topics and posts';

  @override
  String get remoteForumSignedIn => 'Signed in to Forum';

  @override
  String get remoteForumSignInForNotifications => 'Sign in to see notifications';

  @override
  String get remoteForumErrNotifications => 'Couldn’t load notifications';

  @override
  String get remoteForumNoNotifications => 'No notifications yet';

  @override
  String get remoteForumMarkAllRead => 'Mark all read';

  @override
  String get remoteForumSomeone => 'Someone';

  @override
  String remoteForumNotificationMention(String who) {
    return '$who mentioned you';
  }

  @override
  String remoteForumNotificationGroupMention(String who) {
    return '$who mentioned your group';
  }

  @override
  String remoteForumNotificationReply(String who) {
    return '$who replied to you';
  }

  @override
  String remoteForumNotificationQuote(String who) {
    return '$who quoted you';
  }

  @override
  String remoteForumNotificationEdit(String who) {
    return '$who edited your post';
  }

  @override
  String remoteForumNotificationLikes(String who, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$who and others ($count people) liked your post',
      one: '$who liked your post',
    );
    return '$_temp0';
  }

  @override
  String remoteForumNotificationLike(String who) {
    return '$who liked your post';
  }

  @override
  String remoteForumNotificationLikedPosts(String who, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$who liked $count of your posts',
      one: '$who liked 1 of your posts',
    );
    return '$_temp0';
  }

  @override
  String remoteForumNotificationReaction(String who) {
    return '$who reacted to your post';
  }

  @override
  String remoteForumNotificationMessage(String who) {
    return '$who sent you a private message';
  }

  @override
  String remoteForumNotificationMessageInvite(String who) {
    return '$who invited you to a private message';
  }

  @override
  String remoteForumNotificationTopicInvite(String who) {
    return '$who invited you to a topic';
  }

  @override
  String remoteForumNotificationNewReply(String who) {
    return '$who posted a new reply';
  }

  @override
  String remoteForumNotificationNewTopic(String who) {
    return '$who posted a new topic';
  }

  @override
  String remoteForumNotificationLink(String who) {
    return '$who linked to your post';
  }

  @override
  String remoteForumNotificationBadge(String badge) {
    return 'Earned the “$badge” badge';
  }

  @override
  String remoteForumNotificationMoved(String who) {
    return '$who moved your post';
  }

  @override
  String get remoteForumBookmarkReminder => 'Bookmark reminder';

  @override
  String get remoteForumTopicReminder => 'Topic reminder';

  @override
  String get remoteForumPostApproved => 'Your post was approved';

  @override
  String get remoteForumAdminProblems => 'Forum has issues to resolve';

  @override
  String get remoteForumNewNotification => 'New notification';

  @override
  String get remoteForumUnread => 'Unread';

  @override
  String get remoteForumErrShareCode => 'Couldn’t open share code';

  @override
  String get remoteForumPoll => 'Poll';

  @override
  String get remoteForumVideo => 'Video';

  @override
  String get remoteForumEmbed => 'Embedded content';

  @override
  String get remoteForumVoteOnWeb => 'Vote on Web';

  @override
  String get remoteForumErrSearch => 'Couldn’t search';

  @override
  String remoteForumNoSearchResults(String term) {
    return 'No results for “$term”';
  }

  @override
  String get remoteForumBookmarkRemoved => 'Bookmark removed';

  @override
  String get remoteForumBookmarkAdded => 'Bookmarked';

  @override
  String get remoteLinkCopied => 'Link copied';

  @override
  String get remoteForumErrTopic => 'Couldn’t open this topic';

  @override
  String get remoteForumTopicClosed => 'Topic is closed';

  @override
  String get remoteForumReplyHint => 'Write a reply…';

  @override
  String get remoteForumSignInToReply => 'Sign in to reply';

  @override
  String remoteForumReplyTo(String username) {
    return 'Reply to @$username';
  }

  @override
  String get remoteForumPostDeleted => 'Post deleted';

  @override
  String get remoteForumPostHidden => 'Post hidden';

  @override
  String get remoteForumUnlike => 'Unlike';

  @override
  String get remoteForumLike => 'Like';

  @override
  String get remoteForumRemoveBookmark => 'Remove bookmark';

  @override
  String get remoteForumBookmark => 'Bookmark';

  @override
  String get remoteForumActionPinned => 'Pinned the topic';

  @override
  String get remoteForumActionUnpinned => 'Unpinned the topic';

  @override
  String get remoteForumActionClosed => 'Closed the topic';

  @override
  String get remoteForumActionReopened => 'Reopened the topic';

  @override
  String get remoteForumActionAutoClosed => 'Topic closed automatically';

  @override
  String get remoteForumActionAutoOpened => 'Topic opened automatically';

  @override
  String get remoteForumActionArchived => 'Archived the topic';

  @override
  String get remoteForumActionUnarchived => 'Unarchived the topic';

  @override
  String get remoteForumActionListed => 'Made the topic public';

  @override
  String get remoteForumActionUnlisted => 'Unlisted the topic';

  @override
  String get remoteForumActionSplit => 'Split the topic';

  @override
  String get remoteForumActionBanner => 'Made the topic a banner';

  @override
  String get remoteForumActionRemoveBanner => 'Removed the banner';

  @override
  String get remoteForumActionUpdated => 'Updated the topic';

  @override
  String get remoteLoading => 'Loading';

  @override
  String get remoteForumJustNow => 'Just now';

  @override
  String remoteForumMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count min ago', one: '1 min ago');
    return '$_temp0';
  }

  @override
  String remoteForumHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count h ago', one: '1 h ago');
    return '$_temp0';
  }

  @override
  String remoteForumDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count days ago', one: '1 day ago');
    return '$_temp0';
  }

  @override
  String remoteForumReplyCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count replies', one: '1 reply');
    return '$_temp0';
  }

  @override
  String remoteForumNewReplyCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count new replies', one: '1 new reply');
    return '$_temp0';
  }

  @override
  String get remoteForumNew => 'New';

  @override
  String remoteForumErrorRetry(String error) {
    return '$error · Retry';
  }

  @override
  String get remoteForumNoMore => 'No more';

  @override
  String get remoteHostKeyTrustTitle => 'Trust this host?';

  @override
  String remoteHostKeyFirstConnection(String name, String address) {
    return 'First time connecting to “$name” ($address). Verify the fingerprint to confirm it’s your host.';
  }

  @override
  String get remoteHostKeyTrustConnect => 'Trust and connect';

  @override
  String get remoteHostKeyChangedTitle => 'Identity fingerprint changed';

  @override
  String remoteRelayKeyChangedBody(String name) {
    return 'The identity key for “$name” has changed.\n\nContinue only if you reinstalled its remote plugin—otherwise someone may be impersonating this host.';
  }

  @override
  String remoteRelayKeyFirstBody(String name) {
    return 'First connection to “$name”. Make sure the fingerprint matches the host’s remote plugin before continuing.';
  }

  @override
  String get remoteHostKeyChangeWarning => 'DSH will refuse to connect if the fingerprint changes.';

  @override
  String get remoteHostKeyTrustAgain => 'Trust again';

  @override
  String get remoteHostKeyReading => 'Reading host fingerprint…';

  @override
  String remoteHostSwitcherSemantics(String name, String status) {
    return 'Current host: $name, $status. Switch host';
  }

  @override
  String get remoteSwitchHost => 'Switch host';

  @override
  String get remoteThisPhoneDsh => 'DSH on this phone';

  @override
  String get remoteRemoteLabel => 'Remote';

  @override
  String remoteRemotePlatform(String platform) {
    return 'Remote · $platform';
  }

  @override
  String get remoteRelaySwitchWarning =>
      'DSH Remote connects to one host at a time. Switching disconnects the previous host.';

  @override
  String get remoteConnectComputer => 'Connect a computer or server';

  @override
  String get remoteManageHosts => 'Manage remote hosts';

  @override
  String get remoteConnectionMethods => 'Via SSH or DSH Remote';

  @override
  String get remoteRelayLoginRequired => 'Enter the server address, email and password';

  @override
  String get remoteErrSignIn => 'Couldn’t sign in';

  @override
  String get remoteSelfHostedServer => 'Self-hosted server';

  @override
  String get remoteSelfHostedSignInHelp =>
      'Enter your server URL to sign in with email and password, or switch to it first for other sign-in options.';

  @override
  String get remoteUseServer => 'Use this server';

  @override
  String get remoteServerAddress => 'Server address';

  @override
  String get remoteEmail => 'Email';

  @override
  String get remotePassword => 'Password';

  @override
  String get remoteRestoreServer => 'Restore default server dsh.r2049.cn';

  @override
  String get remoteConsole => 'Remote console';

  @override
  String get remoteHostsIntro => 'Keep using DSH from your computer or server on your phone';

  @override
  String get remoteSshHosts => 'SSH hosts';

  @override
  String get remoteSshRequirements => 'Host needs SSH enabled and DSH installed';

  @override
  String get remoteAddSshHost => 'Add SSH host';

  @override
  String get remoteSshDirect => 'No third-party server';

  @override
  String get remoteWebConsole => 'Web remote console';

  @override
  String get remoteWebConsoleProvider => 'dsh.r2049.cn · Third-party page';

  @override
  String remoteActiveHost(String name) {
    return 'Using “$name”';
  }

  @override
  String get remoteSwitchToPhone => 'Use this phone';

  @override
  String get remoteSignInAgain => 'Sign in again';

  @override
  String get remoteHostSettings => 'Host settings';

  @override
  String get remoteReconnect => 'Reconnect';

  @override
  String get remoteReconnectingEllipsis => 'Reconnecting…';

  @override
  String remoteReconnectReason(String reason) {
    return 'Reconnecting · $reason';
  }

  @override
  String get remoteConnectedEncrypted => 'Connected · End-to-end encrypted';

  @override
  String remoteConnectedVia(String path) {
    return 'Connected · $path · End-to-end encrypted';
  }

  @override
  String get remotePathDirect => 'Direct';

  @override
  String get remotePathTurn => 'TURN';

  @override
  String get remotePathRelay => 'Relay';

  @override
  String remoteConnectedSsh(String address) {
    return 'Connected · SSH $address';
  }

  @override
  String get remoteErrRefreshHosts => 'Couldn’t refresh host list';

  @override
  String get remoteSwitchWarning => 'Connects to one host at a time. Switching disconnects the previous host.';

  @override
  String remoteHostOfflineHint(String name) {
    return '“$name” is offline. Start DSH on that computer and try again.';
  }

  @override
  String get remoteRefreshHosts => 'Refresh hosts';

  @override
  String get remoteSignOut => 'Sign out';

  @override
  String get remoteErrHostsRetry => 'Couldn’t load hosts · Tap to retry';

  @override
  String get remoteNoHosts => 'No hosts yet';

  @override
  String get remoteRelaySetupHelp => 'Install the remote plugin in the host’s DSH and sign in';

  @override
  String get remoteRelaySignOutTitle => 'Sign out of DSH Remote?';

  @override
  String get remoteRelaySignOutBody =>
      'Removes this phone from your account. DSH and chats on your hosts stay intact, and you can sign in again anytime.';

  @override
  String get remoteRelaySignInTitle => 'Sign in to DSH Remote';

  @override
  String get remoteRelaySignInHelp => 'No network setup. End-to-end encrypted connection.';

  @override
  String get remoteBrowserSignIn => 'Sign in in browser';

  @override
  String remoteSignInWithProvider(String provider) {
    return 'Continue with $provider';
  }

  @override
  String get remoteComingSoon => 'Coming soon';

  @override
  String get remoteSelfHostedEmailSignIn => 'Self-hosted server · Email sign-in';

  @override
  String get remoteBrowserSignInPending => 'Finish signing in in your browser…';

  @override
  String get remoteCopySignInLink => 'Copy sign-in link';

  @override
  String get remoteSshAddressRequired => 'Enter a host address (IP or domain)';

  @override
  String get remoteSshUsernameRequired => 'Enter a username';

  @override
  String get remoteSshPasswordRequired => 'Enter an SSH password, or use a private key';

  @override
  String get remoteSshKeyRequired => 'Paste the full private key (starting with -----BEGIN)';

  @override
  String get remoteHostKeyResetTitle => 'Reset host fingerprint?';

  @override
  String get remoteHostKeyResetBody =>
      'Only reset if the host was reinstalled or replaced. You’ll verify its fingerprint again on next connect.';

  @override
  String get remoteReset => 'Reset';

  @override
  String remoteDeleteHostTitle(String name) {
    return 'Delete “$name”?';
  }

  @override
  String get remoteDeleteHostBody =>
      'Deletes this host’s settings, saved password, and private key from this phone. DSH and chats on the host stay intact.';

  @override
  String remoteErrReadKey(String error) {
    return 'Couldn’t read: $error';
  }

  @override
  String get remoteErrPublicKeyFile => 'This isn’t a private key. Choose the file without .pub (such as id_ed25519).';

  @override
  String get remotePrivateKeyImported => 'Private key imported. You can delete the original file.';

  @override
  String get remoteEditHost => 'Edit host';

  @override
  String get remoteSshHostIntro => 'Connect to DSH on your computer or server';

  @override
  String get remoteHostBasicInfo => 'Basic information';

  @override
  String get remoteHostNameHint => 'For example: computer, home Mac';

  @override
  String get remoteHost => 'Host';

  @override
  String get remoteHostAddressHint => '192.168.1.20 or example.com';

  @override
  String get remoteUsername => 'Username';

  @override
  String get remotePort => 'Port';

  @override
  String get remoteAuthentication => 'Sign-in method';

  @override
  String get remotePasswordStorageHelp => 'Saved only on this phone, encrypted by Android Keystore';

  @override
  String get remoteKeyStorageHelp =>
      'Saved only on this phone, encrypted by Android Keystore. Supports Ed25519, RSA and ECDSA.';

  @override
  String get remotePasswordStorageHelpIos => 'Saved only on this phone, encrypted by the system keychain';

  @override
  String get remoteKeyStorageHelpIos =>
      'Saved only on this phone, encrypted by the system keychain. Supports Ed25519, RSA and ECDSA.';

  @override
  String get remotePrivateKey => 'Private key';

  @override
  String get remoteShow => 'Show';

  @override
  String get remoteImportKeyFile => 'Import from file';

  @override
  String get remotePrivateKeyPassword => 'Private key passphrase (optional)';

  @override
  String get remoteStartCommand => 'Start command';

  @override
  String get remoteStartCommandHelp => 'If installed with nvm, you can enter the full path';

  @override
  String get remoteWorkingDirectory => 'Working directory (optional)';

  @override
  String get remoteWorkingDirectoryHelp => 'Default folder for new chats. Supports ~/.';

  @override
  String get remoteHostFingerprint => 'Host fingerprint';

  @override
  String get remoteHostKeyNotConfirmed => 'Not confirmed yet';

  @override
  String get remoteHostKeyFirstCheck => 'You’ll be asked to check the fingerprint on first connection';

  @override
  String get remoteDeleteHost => 'Delete this host';

  @override
  String get remoteTesting => 'Testing';

  @override
  String get remoteTestConnection => 'Test';

  @override
  String get remoteHostedUpdateRequired => 'Update DSH to open this link';

  @override
  String get remoteHostedCannotOpen => 'Can’t open this link';

  @override
  String get remoteOpening => 'Opening…';

  @override
  String get remoteHostedNeverExpires => 'Never expires';

  @override
  String get remoteHostedExpired => 'Expired';

  @override
  String get remoteHostedExpiresToday => 'Expires today';

  @override
  String get remoteHostedExpiresTomorrow => 'Expires tomorrow';

  @override
  String remoteHostedExpiresOn(String date) {
    return 'Expires $date';
  }

  @override
  String get remoteHostedDeleteTitle => 'Delete this link?';

  @override
  String remoteHostedDeleteBody(String title) {
    return 'The link for “$title” will stop working immediately';
  }

  @override
  String get remoteHostedLinkDeleted => 'Link deleted';

  @override
  String get remoteUndo => 'Undo';

  @override
  String get remoteHostedMyLinks => 'My shared links';

  @override
  String get remoteHostedNoLinks => 'No shared links yet';

  @override
  String get remoteHostedErrDeleteNetwork => 'Couldn’t delete. Check your connection and try again.';

  @override
  String get remoteHostedErrDelete => 'Couldn’t delete. Try again later.';

  @override
  String get remoteDirectoryPickerTitle => 'Choose folder';

  @override
  String get remoteDirectoryChoose => 'Choose';

  @override
  String get remoteDirectoryDefault => 'Default working directory';

  @override
  String get remoteDirectoryHome => 'Home';

  @override
  String get remoteDirectoryPhoneStorage => 'Phone storage';

  @override
  String get remoteDirectoryDownloads => 'Downloads';

  @override
  String get remoteDirectoryDownloadsPath => 'Phone storage/Download';

  @override
  String get remoteDirectoryDocuments => 'Documents';

  @override
  String get remoteDirectoryDocumentsPath => 'Phone storage/Documents';

  @override
  String get remoteDirectoryLocations => 'Locations';

  @override
  String get remoteDirectoryRecent => 'Recent';

  @override
  String get remoteDirectoryEnterPath => 'Enter path';

  @override
  String get remoteDirectoryGo => 'Go';

  @override
  String get remoteDirectoryAbsolutePath => 'Enter the full path, like /root/workspace or C:/Users/me';

  @override
  String get remoteDirectoryNewFolder => 'New folder';

  @override
  String remoteDirectoryParentCaption(String name) {
    return 'In “$name”';
  }

  @override
  String get remoteDirectoryFolderName => 'Folder name';

  @override
  String get remoteDirectoryRoot => 'Root';

  @override
  String get remoteDirectoryErrCreate => 'Couldn’t create folder';

  @override
  String get remoteDirectoryNoSubfolders => 'No subfolders here';

  @override
  String get remoteDirectoryHideHidden => 'Hide hidden folders';

  @override
  String remoteDirectoryShowHidden(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Show $count hidden folders',
      one: 'Show 1 hidden folder',
    );
    return '$_temp0';
  }

  @override
  String get remoteDirectoryTruncated => 'Too many folders. Only the first ones are listed.';

  @override
  String get remoteWorkspaceAdd => 'Add workspace';

  @override
  String remoteWorkspaceAdded(String name) {
    return 'Added “$name”';
  }

  @override
  String get remoteWorkspaceErrAdd => 'Couldn’t add workspace';

  @override
  String get remoteWorkspaceNoChats => 'No chats';

  @override
  String remoteWorkspaceChatCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count chats', one: '1 chat');
    return '$_temp0';
  }

  @override
  String get remoteWorkspaceErrRename => 'Couldn’t rename';

  @override
  String remoteWorkspaceRemoved(String name) {
    return 'Removed “$name”';
  }

  @override
  String get remoteWorkspaceErrRemove => 'Couldn’t remove workspace';

  @override
  String get remoteWorkspaceRename => 'Rename workspace';

  @override
  String get remoteWorkspaceName => 'Workspace name';

  @override
  String get remoteWorkspaceNameRequired => 'Give it a name';

  @override
  String remoteWorkspaceRemoveTitle(String name) {
    return 'Remove “$name”?';
  }

  @override
  String get remoteWorkspaceRemoveBody => 'Folder and chats stay';

  @override
  String get remoteWorkspaceRemove => 'Remove';

  @override
  String get remoteWorkspace => 'Workspace';

  @override
  String get remoteWorkspaceNewChatHere => 'New chat here';

  @override
  String get remoteWorkspaceUnpin => 'Unpin';

  @override
  String get remoteWorkspaceGroup => 'Group';

  @override
  String get remoteWorkspaceUngrouped => 'Ungrouped';

  @override
  String get remoteWorkspaceRemoveAction => 'Remove workspace';

  @override
  String get remoteWorkspaceNewGroup => 'New group';

  @override
  String get remoteWorkspaceGroupName => 'Group name';

  @override
  String remoteDirectoryPhonePath(String path) {
    return 'Phone storage/$path';
  }

  @override
  String get remoteDirectoryInvalidName => 'Name can’t contain “/”';

  @override
  String get remoteWorkspaceErrNameConflict => 'A workspace with this name already exists';

  @override
  String get remoteWorkspaceErrInvalidPath => 'This folder can’t be used as a workspace';

  @override
  String get remoteWorkspaceErrNotFound => 'This workspace no longer exists';

  @override
  String get remoteDirectoryErrUnreadable => 'Couldn’t open this folder';

  @override
  String get remoteDirectoryErrExists => 'A folder with this name already exists';

  @override
  String get remoteDirectoryErrUnavailable => 'This host can’t browse folders here';

  @override
  String get remoteWorkspaceErrUnsupported => 'This host doesn’t support this action';

  @override
  String get remoteWorkspaceAllChats => 'All chats';

  @override
  String remoteWorkspaceSwitcherSemantics(String name) {
    return 'Workspace: $name. Switch workspace';
  }

  @override
  String get remoteWorkspaceManage => 'Manage workspaces';

  @override
  String get remoteWorkspaceErrLoad => 'Couldn’t load workspaces';

  @override
  String get remoteWorkspaceEmpty => 'No workspaces yet';

  @override
  String get remoteWorkspaceEmptyHint => 'Add the folders you use most';

  @override
  String remoteWorkspaceCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count workspaces', one: '1 workspace');
    return '$_temp0';
  }

  @override
  String remoteDirectoryConfirmFolder(String action, String name) {
    return '$action “$name”';
  }

  @override
  String remoteHostKeyMismatchDetail(String saved, String received, String type) {
    return 'If the host was reinstalled or replaced, reset its fingerprint in host settings.\nSaved: $saved\nReceived: $received ($type)';
  }

  @override
  String remoteForumCompactReplies(int count, String label) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$label replies', one: '$label reply');
    return '$_temp0';
  }

  @override
  String remoteForumCompactViews(int count, String label) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$label views', one: '$label view');
    return '$_temp0';
  }

  @override
  String remoteForumYearDate(int year, String month, int day) {
    String _temp0 = intl.Intl.selectLogic(month, {
      '1': 'Jan',
      '2': 'Feb',
      '3': 'Mar',
      '4': 'Apr',
      '5': 'May',
      '6': 'Jun',
      '7': 'Jul',
      '8': 'Aug',
      '9': 'Sep',
      '10': 'Oct',
      '11': 'Nov',
      '12': 'Dec',
      'other': '$month',
    });
    return '$_temp0 $day, $year';
  }

  @override
  String remoteHostedMonthDate(String month, int day) {
    String _temp0 = intl.Intl.selectLogic(month, {
      '1': 'Jan',
      '2': 'Feb',
      '3': 'Mar',
      '4': 'Apr',
      '5': 'May',
      '6': 'Jun',
      '7': 'Jul',
      '8': 'Aug',
      '9': 'Sep',
      '10': 'Oct',
      '11': 'Nov',
      '12': 'Dec',
      'other': '$month',
    });
    return '$_temp0 $day';
  }

  @override
  String remoteHostedYearDate(int year, String month, int day) {
    String _temp0 = intl.Intl.selectLogic(month, {
      '1': 'Jan',
      '2': 'Feb',
      '3': 'Mar',
      '4': 'Apr',
      '5': 'May',
      '6': 'Jun',
      '7': 'Jul',
      '8': 'Aug',
      '9': 'Sep',
      '10': 'Oct',
      '11': 'Nov',
      '12': 'Dec',
      'other': '$month',
    });
    return '$_temp0 $day, $year';
  }

  @override
  String remoteForumTenThousands(String value) {
    return '$value × 10,000';
  }

  @override
  String get remoteForumSemanticsSeparator => ', ';

  @override
  String remoteHostKeyVerifyCommand(String command) {
    return 'Run $command on the host to verify this fingerprint. DSH will block connections if it ever changes.';
  }

  @override
  String remoteSshInstallCommand(String command) {
    return 'DSH not installed? Run $command on the host.';
  }

  @override
  String remoteRelayProvider(String project) {
    return 'Service by $project';
  }

  @override
  String remoteRelayProviderServer(String project, String server) {
    return 'Service by $project · Current server: $server';
  }

  @override
  String remoteQuotedHostName(String name) {
    return '“$name”';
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
  String get remoteNetworkDetails => 'Network details';

  @override
  String get remoteNetworkAutomatic =>
      'Automatically tries LAN → P2P → TURN → Relay, with end-to-end encryption throughout.';

  @override
  String get remoteNetworkCurrentPath => 'Current path';

  @override
  String get remoteNetworkConnectDuration => 'Connection time';

  @override
  String get remoteNetworkRoundTripTime => 'Round-trip time (RTT)';

  @override
  String get remoteNetworkUnmeasured => 'Not measured';

  @override
  String get remoteNetworkUnknownPath => 'Not confirmed';

  @override
  String remoteNetworkMilliseconds(int value) {
    return '$value ms';
  }

  @override
  String get remoteNetworkMeasure => 'Refresh network / measure latency';

  @override
  String get remoteNetworkMeasuring => 'Measuring…';

  @override
  String get remoteNetworkMeasureFailed => 'Couldn’t measure latency. Try again later.';

  @override
  String get remoteNetworkDisconnected => 'Disconnected. Reconnect to measure latency.';

  @override
  String get remoteNetworkFallback => 'Fallback reason';

  @override
  String get remoteNetworkFallbackUnknown => 'Direct connection failed; switched to an available route.';

  @override
  String get remoteNetworkFallbackWebrtcUnavailable => 'WebRTC is unavailable on this device; using Relay.';

  @override
  String get remoteNetworkFallbackDirectFailed => 'LAN / P2P failed; tried fallback route.';

  @override
  String get remoteNetworkFallbackDirectTimeout => 'LAN / P2P timed out; tried fallback route.';

  @override
  String get remoteNetworkFallbackDirectRecentlyFailed => 'Recent direct attempt failed; using relay for now.';

  @override
  String get remoteNetworkFallbackTurnUnavailable => 'TURN is unavailable; using Relay.';

  @override
  String get remoteNetworkFallbackTurnFailed => 'TURN couldn’t connect; using Relay.';

  @override
  String get remoteNetworkFallbackTurnTimeout => 'TURN timed out; using Relay.';

  @override
  String get remoteNetworkFallbackPathUnverified => 'The WebRTC route type hasn’t been confirmed.';

  @override
  String get remoteNetworkSnapshotHint => 'Shows the last measured route and latency. Refresh to retest.';

  @override
  String get remoteNetworkObservedAt => 'Last checked';

  @override
  String get remoteHostedLoadFailed => 'Couldn’t load saved links. Please retry.';

  @override
  String get remoteHostedSaveFailed => 'Couldn’t save link changes. Please retry.';

  @override
  String get remoteHostedDeleteSaveFailed => 'Deletion didn’t save—the link is still active. Please retry.';

  @override
  String get remoteHostedUndoUnsaved =>
      'Deletion cancelled for now, but the undo wasn’t saved and may resume after restart. Retry saving in “My shared links”.';

  @override
  String get remoteHostedUndoFailed => 'Couldn’t restore sharing—deletion may have started. Check “My shared links”.';

  @override
  String get remoteHostedCreatedUnsaved =>
      'Link created and ready to share, but not saved locally. Keep a copy and retry saving in “My shared links”.';

  @override
  String get remoteHostedStopFailed => 'Couldn’t stop sharing—the link is still active. Please retry.';

  @override
  String get remoteNetworkLocalIpVersion => 'Phone ICE IP version';

  @override
  String get remoteNetworkRemoteIpVersion => 'Host ICE IP version';

  @override
  String get remoteNetworkIceProtocol => 'ICE protocol';

  @override
  String get remoteCompactHistory => 'Compact history';

  @override
  String get remoteErrHistoryModeChanged =>
      'This host no longer supports compact history. Switch hosts and back, or restart the app to reload.';

  @override
  String get remoteCompactHistoryHint =>
      'Trims tool details in older messages while keeping live replies and approvals intact.\n\nApplies after switching hosts or restarting the app; older hosts still send full history.';

  @override
  String get searchKwRemoteCompactHistory => 'compact slim lite history tools transfer bandwidth remote';

  @override
  String get devicesTitle => 'Signed-in devices';

  @override
  String get devicesHint => 'Phones, computers and browsers signed in to this host. Sign out any you don’t recognize.';

  @override
  String get devicesEntryHint => 'See which devices are connected to this host';

  @override
  String get devicesLoadFailed => 'Couldn’t load the device list';

  @override
  String get devicesUnavailable => 'This host doesn’t provide a device list';

  @override
  String get devicesThisDevice => 'This device';

  @override
  String get devicesOnline => 'Online';

  @override
  String devicesLastSignIn(String when) {
    return 'Signed in $when';
  }

  @override
  String get devicesInsecure => 'Not encrypted';

  @override
  String get devicesKindPhone => 'Phone';

  @override
  String get devicesKindDesktop => 'Desktop app';

  @override
  String get devicesKindBrowser => 'Browser';

  @override
  String get devicesKindOther => 'Other device';

  @override
  String get devicesSignOut => 'Sign out';

  @override
  String devicesSignOutTitle(String name) {
    return 'Sign out “$name”?';
  }

  @override
  String get devicesSignOutBody => 'It will have to sign in again to connect to this host.';

  @override
  String devicesSignedOut(String name) {
    return '“$name” has been signed out';
  }

  @override
  String devicesSignOutUnconfirmed(String name) {
    return 'Couldn’t confirm “$name” is fully signed out. Some sign-ins may already be revoked; check again shortly.';
  }

  @override
  String get devicesSignOutNotFound => 'That device couldn’t be found. It may have signed out already.';

  @override
  String get devicesSignOutInProgress => 'Signing out. Check again in a moment.';

  @override
  String get devicesSignOutUnsupported => 'This device’s sign-in can’t be revoked remotely';

  @override
  String get devicesSignOutFailed => 'Couldn’t sign out. Try again.';

  @override
  String get dsImportTitle => 'Import DeepSeek chats';

  @override
  String dsImportHint(int max) {
    return 'Your DeepSeek chat history comes into this workspace, one session per chat, up to $max at a time.';
  }

  @override
  String get dsImportUnavailable => 'This host can’t import DeepSeek chats';

  @override
  String get dsImportFromAccount => 'From the host’s DeepSeek account';

  @override
  String get dsImportFromAccountHint =>
      'The host asks DeepSeek for an export, then downloads and imports it. This can take a few minutes.';

  @override
  String get dsImportFromArchive => 'Choose an export ZIP';

  @override
  String get dsImportFromArchiveHint => 'The file from “Export all chats” in DeepSeek’s settings';

  @override
  String get dsImportStarting => 'Starting…';

  @override
  String get dsImportExporting => 'DeepSeek is preparing the export…';

  @override
  String dsImportDownloading(String received, String total) {
    return 'Downloading the export $received / $total MB';
  }

  @override
  String dsImportProgress(int done, int total) {
    return 'Importing $done / $total';
  }

  @override
  String get dsImportKeepsWritten => 'If you cancel or the connection drops, chats already imported are kept';

  @override
  String dsImportDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count chats', one: '1 chat');
    return 'Imported $_temp0';
  }

  @override
  String dsImportSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count chats couldn’t be imported',
      one: '1 chat couldn’t be imported',
    );
    return '$_temp0';
  }

  @override
  String dsImportOmitted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count more chats are over the limit and weren’t imported',
      one: '1 more chat is over the limit and wasn’t imported',
    );
    return '$_temp0';
  }

  @override
  String get dsImportOpen => 'Open the first one';

  @override
  String get dsImportCancelled => 'Cancelled. Chats already imported are kept.';

  @override
  String get dsImportInterrupted => 'The connection dropped. Chats already imported are kept; you can import again.';

  @override
  String get dsImportFailed => 'Import failed. Try again.';

  @override
  String get dsImportBusy => 'Another import is running on the host. Try again later.';

  @override
  String get dsImportSignedOut => 'The host isn’t signed in to DeepSeek, or the account has no chats';

  @override
  String get dsImportExportTimeout => 'DeepSeek took too long to export. Try again later.';

  @override
  String get dsImportExportFailed => 'Couldn’t get the export from DeepSeek. Try again later.';

  @override
  String get dsImportTooLarge => 'The file is larger than the host allows';

  @override
  String get dsImportNotExport => 'This isn’t a DeepSeek export ZIP, or it’s damaged';

  @override
  String get dsImportEmpty => 'The export has no chats';

  @override
  String get dsImportNoWorkspace => 'This workspace no longer exists';

  @override
  String get dsImportPhaseExport => 'Export';

  @override
  String get dsImportPhaseDownload => 'Download';

  @override
  String get dsImportPhaseWrite => 'Write';

  @override
  String get dsImportWriting => 'Writing sessions';

  @override
  String get devicesSignOutShort => 'Sign out';

  @override
  String get execHostTitle => 'Runs on';

  @override
  String get execHostLocal => 'This host';

  @override
  String get execHostLocalHint => 'Commands and files stay on the machine DSH runs on';

  @override
  String get execHostHint =>
      'Where this session’s commands and file reads and writes happen. Other computers connect over SSH: pick one, then a folder.';

  @override
  String get execHostPickFolder => 'Pick a folder';

  @override
  String get execHostFailed => 'That didn’t change. Try again';

  @override
  String get execHostListFailed => 'Couldn’t read this computer’s folders';

  @override
  String get execHostNoFolders => 'No folders in here';

  @override
  String get execHostTruncated => 'Too many folders; only some are listed';

  @override
  String execHostRunHere(String folder) {
    return 'Run in “$folder”';
  }

  @override
  String get execHostRunHereEmpty => 'Run here';

  @override
  String get execHostLocalPhone => 'This phone';

  @override
  String get execHostLocalPhoneHint => 'Commands and files stay on this phone';

  @override
  String get execHostEmptyTitle => 'No computers to run on yet';

  @override
  String get execHostEmptyRemote => 'Add a Host to ~/.ssh/config on the computer DSH runs on, and it shows up here.';

  @override
  String get execHostEmptyLocal =>
      'Computers you add under Remote show up here. Pick one and commands run there while the conversation stays on your phone.';

  @override
  String get execHostAdd => 'Add a computer';

  @override
  String execHostConnecting(String host) {
    return 'Connecting to $host…';
  }

  @override
  String get execHostPreparing =>
      'The first connection sets up a place to run on this computer. It can take half a minute';

  @override
  String get execHostHome => 'Home';

  @override
  String get execHostEnterPath => 'Enter a path';

  @override
  String get execHostPathHint => 'Full path';

  @override
  String execHostHiddenCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count more hidden folders',
      one: '1 more hidden folder',
    );
    return '$_temp0';
  }

  @override
  String get execHostShowHidden => 'Show';

  @override
  String get execHostErrNoFolder => 'That folder isn’t on this computer';

  @override
  String get execHostErrUnknownHost => 'This computer is no longer on the list';

  @override
  String get execHostErrRefused => 'This session can’t change where it runs right now';

  @override
  String get execHostErrHostKey => 'This computer’s host key doesn’t match the one on record, so it wasn’t connected';

  @override
  String get execHostErrAuth => 'Sign-in was refused. Check the user name and key';

  @override
  String get execHostErrNoHost => 'Couldn’t find this computer. Check the address';

  @override
  String get execHostErrConnRefused => 'This computer refused the connection. Make sure SSH is on';

  @override
  String get execHostErrNetwork => 'Couldn’t reach this computer. Check the network';

  @override
  String get execHostErrPrepare => 'Couldn’t set up a place to run on this computer';

  @override
  String get execHostErrUnavailable => 'Couldn’t reach this computer';

  @override
  String get remotePairEntry => 'Pair a computer by scanning';

  @override
  String get remotePairEntryHint =>
      'Scan the QR code in your computer’s Remote plugin. No Remote account needed (sign in to DeepSeek first).';

  @override
  String get remotePairAddComputer => 'Add a computer by scanning';

  @override
  String get remotePairTitle => 'Pair a computer';

  @override
  String get remotePairSubtitle => 'No Remote account needed; your DeepSeek password and tokens are never sent.';

  @override
  String get remotePairNeedsDeepSeek => 'Sign in to DeepSeek first';

  @override
  String get remotePairNeedsDeepSeekBody =>
      'Sign in to DeepSeek in DSH Go first.\n\nPairing only sends your account ID to label this phone—never your password, cookie, or token.';

  @override
  String get remotePairScanHint => 'Scan the pairing QR code in your computer’s Remote plugin';

  @override
  String get remotePairPasteLink => 'Paste pairing link';

  @override
  String get remotePairPasteEmpty => 'No pairing link on the clipboard';

  @override
  String get remotePairScannerFailed => 'QR scanner unavailable. Paste the pairing link instead.';

  @override
  String get remotePairFromImage => 'From photos';

  @override
  String get remotePairImageNoCode => 'No QR code found in that image';

  @override
  String get remotePairCameraDenied =>
      'Camera access denied. Enable it in Settings, or use “From photos” or “Paste pairing link”.';

  @override
  String get remotePairCameraFailed => 'Couldn’t open camera. Try “From photos” or “Paste pairing link”.';

  @override
  String get remotePairSystemScan => 'Scan';

  @override
  String get remotePairSystemScanHint => 'Uses the system scanner; also supports picking a screenshot';

  @override
  String get remotePairReading => 'Reading the pairing code…';

  @override
  String get remotePairConfirmTitle => 'Connect to this computer?';

  @override
  String get remotePairComputer => 'Computer';

  @override
  String get remotePairServer => 'Server';

  @override
  String get remotePairFingerprint => 'Computer fingerprint';

  @override
  String get remotePairFingerprintHint => 'Make sure this matches the fingerprint in your computer’s Remote plugin.';

  @override
  String get remotePairConfirm => 'Yes, pair this computer';

  @override
  String get remotePairNotThis => 'Not this one, scan again';

  @override
  String get remotePairClaiming => 'Getting a verification code…';

  @override
  String get remotePairCodeTitle => 'Enter this 8-digit code on the computer';

  @override
  String remotePairCodeSemantics(String digits) {
    return 'Verification code $digits';
  }

  @override
  String get remotePairCodeHint =>
      'Enter it in your computer’s Remote plugin and click “Confirm binding”. Nothing else needed here.';

  @override
  String get remotePairOneAttempt => 'One shot only: a wrong code voids this pairing, and you’ll need a new QR code.';

  @override
  String remotePairWaiting(String countdown) {
    return 'Waiting for the computer · $countdown left';
  }

  @override
  String get remotePairApproved => 'The computer confirmed. Finishing…';

  @override
  String get remotePairCodeExpired => 'The code expired. Show a new pairing code on the computer.';

  @override
  String remotePairConnecting(String name) {
    return 'Paired. Connecting to $name…';
  }

  @override
  String get remotePairFailedTitle => 'Couldn’t pair';

  @override
  String remotePairOtherServerBody(String server) {
    return 'This QR code is from $server, not your current Remote server.\n\nSwitch and continue? Both sign-ins stay saved.';
  }

  @override
  String get remotePairSwitchServer => 'Switch server and continue';

  @override
  String get remotePairScanAgain => 'Scan again';

  @override
  String get remotePairErrInvalidCode => 'That isn’t a DSH Go pairing code';

  @override
  String get remotePairErrOtherServer => 'This code is from another Remote server';

  @override
  String get remotePairErrUnsupported => 'This Remote server doesn’t support pairing by scanning yet';

  @override
  String get remotePairErrExpired => 'QR code expired or already used. Generate a new one on your computer.';

  @override
  String get remotePairErrCodeRejected =>
      'Wrong code entered, so this pairing is void. Generate a new QR code on your computer.';

  @override
  String get remotePairErrCancelled => 'Pairing cancelled';

  @override
  String get remotePairErrAccountConflict =>
      'This phone is signed in to a different Remote account than your computer.\n\nYour current sign-in is unchanged. Sign out of Remote first to switch.';

  @override
  String get remotePairErrIdentity => 'Device mismatch—pairing stopped. Generate a new QR code on your computer.';

  @override
  String get remotePairErrHostLimit => 'This account has reached its computer limit';

  @override
  String get remotePairErrNetwork => 'Can’t reach the Remote server. Check your network and try again.';

  @override
  String get remotePairErrFailed => 'Pairing didn’t finish. Scan again.';

  @override
  String remotePairSwitchFailedTitle(String name) {
    return 'Paired with $name';
  }

  @override
  String get remotePairSwitchFailedBody => 'Couldn’t switch to it yet. Retry or select it under “Remote hosts”.';

  @override
  String get remotePairDone => 'Done';

  @override
  String get remotePairErrPinSave =>
      'Paired, but couldn’t save the computer’s fingerprint. Generate a new QR code and scan again.';

  @override
  String get stateWorkspaceFilesHint => 'Files uploaded to the current workspace:';

  @override
  String get stateRemoteUploadNameInvalid =>
      'The host rejected the filename. Shorten it or remove special characters and try again.';

  @override
  String get stateRemoteUploadWorkspaceUnavailable => 'This chat has no writable working directory';

  @override
  String get stateRemoteUploadWorkspaceChanged => 'The working directory changed. Check it before uploading again.';

  @override
  String get stateRemoteUploadLimit => 'The host refused the upload. Check the file size or try again later.';

  @override
  String get stateRemoteUploadUnsupported =>
      'This host does not support file uploads. Update its Remote plugin and reconnect.';

  @override
  String get stateRemoteUploadTooLarge => 'The file exceeds the remote upload protocol\'s size limit';

  @override
  String get remoteWebTitle => 'DSH Web';

  @override
  String get remoteWebOpening => 'Opening DSH Web…';

  @override
  String get remoteWebFailed => 'Couldn’t open DSH Web';

  @override
  String get remoteWebRefresh => 'Refresh home page';

  @override
  String get remoteWebBusy => 'Too many people are using this right now. Please try again later.';

  @override
  String get remoteWebPairingRequired => 'Connection authorization expired. Reconnect or pair the Host again.';

  @override
  String get remoteWebHostNotReady =>
      'The Host web page is not ready. Start DSH Web and update the Remote plugin to 0.6.6 or later.';

  @override
  String get remoteWebReconnect => 'Disconnected. Reconnect to the Host before reopening.';

  @override
  String get remoteWebUnsafeUrl =>
      'The web address could not be verified. Opening was stopped. Check the Host configuration.';

  @override
  String get remoteWebExchangeRejected => 'Access verification failed. Try again.';

  @override
  String get remoteWebSessionExpired => 'The web connection expired. Try again.';

  @override
  String get remoteWebPlatformUnavailable =>
      'This platform does not yet support this web entry. Use the native remote interface.';

  @override
  String get remoteWebTryAgain => 'Temporarily unable to open the page. Check the Host connection and try again.';

  @override
  String get remoteWebUnavailable => 'Temporarily unable to open. Please try again later.';

  @override
  String get riskDontShowAgain => 'Don’t show again';

  @override
  String get riskAskAi => 'Not sure? Ask AI';

  @override
  String get riskConfirmAlwaysAction => 'Skip confirmation';

  @override
  String get riskFullAccessAction => 'Turn on Full access';

  @override
  String get riskAutoReviewAction => 'Turn on Auto review';

  @override
  String get riskAllowForChatTitle => 'Allow everything in this chat?';

  @override
  String get riskAllowForChatBody =>
      'Commands and changes in this chat run without asking. Turn it off above the message box anytime.';

  @override
  String get riskAllowForChatAction => 'Allow all';

  @override
  String get riskPetOverlayTitle => 'Show over other apps?';

  @override
  String get riskPetOverlayBody =>
      'Allow “Display over other apps” for DSH Go in settings so your pet can appear over other apps.';

  @override
  String get riskPetOverlayAction => 'Open settings';

  @override
  String get askAiTooltip => 'Ask AI';

  @override
  String get askAiHelpTitle => 'Help';

  @override
  String get askAiHelpSubtitle => 'Ask AI about anything here';

  @override
  String askAiAboutApp(String question) {
    return 'About the DSH Go app: $question';
  }

  @override
  String askAiWithGuide(String question) {
    return 'About the DSH Go app: $question\nPlease answer from the attached guide.';
  }

  @override
  String get askAiNoGuide => 'This host doesn’t have the DSH Go guide, so answers may be off';

  @override
  String get askAiQuestionOverview => 'What can DSH Go do, and where should I start?';

  @override
  String get askAiQuestionPhoneControl => 'How does phone control work, and what are the risks?';

  @override
  String get askAiQuestionPhoneAlways =>
      'What changes with “Always skip confirmation” in phone control, and how is it riskier than asking each time?';

  @override
  String get askAiQuestionAppRules =>
      'What is the app list in phone control for, and what are the risks of allowing banking and payment apps?';

  @override
  String get askAiQuestionFullAccess => 'What happens with full access on, and what are the risks?';

  @override
  String get askAiQuestionPhoneFiles =>
      'With “Access phone files” on, which files can AI read and change, and how do I turn it off?';

  @override
  String get askAiQuestionAllowForChat => 'What does “Allow for chat” let through, and how do I turn it off?';

  @override
  String get askAiQuestionPlugins => 'What can plugins do, and what should I watch for with third-party ones?';

  @override
  String get askAiQuestionRemote =>
      'How do I connect my own computer or server, and how is that different from this phone?';

  @override
  String get phoneRuntimeUpgradeBase =>
      'Update paused: the new engine may not match your Linux environment. Everything you installed is intact.\n\nMake a full backup and contact the maintainer to migrate—don’t reset or uninstall the app.';

  @override
  String get phoneRuntimeUpgradeManifest =>
      'Couldn’t verify the runtime update manifest. Update paused and your environment is intact. Check the APK and contact the maintainer—don’t reset.';

  @override
  String get phoneRuntimeUpgradeInterrupted =>
      'Runtime upgrade was interrupted; your data and recovery files are safe. Try installing again—if it still fails, export diagnostics for the maintainer without resetting or deleting recovery folders.';

  @override
  String get phoneRuntimeUpgradeSymlink =>
      'Update paused because a system path uses a custom symlink. Your environment is intact—back it up and contact the maintainer.';

  @override
  String get phoneRuntimeUpgradeRunning =>
      'Engine or leftover processes are still stopping, so the update hasn’t started. Stop the local engine, wait for cleanup, and retry—no need to reset.';

  @override
  String get schemaDocumentationTitle => 'Field descriptions';

  @override
  String get schemaDocumentationOverview => 'Overview';

  @override
  String get schemaDocumentationEach => 'Each item';

  @override
  String schemaDocumentationPosition(int position) {
    return 'Item $position';
  }

  @override
  String schemaDocumentationOption(int option) {
    return 'Option $option';
  }

  @override
  String get searchApiKey => 'API Key';

  @override
  String get searchNeedsLocal => 'Available on this phone\'s engine';

  @override
  String get searchNeedsPhoneControl => 'Available once phone control is on';

  @override
  String get searchNeedsNativeUi => 'Available in the native interface';

  @override
  String get searchNeedsEngineField => 'Available when the host has it';

  @override
  String get searchNeedsAnimations => 'Available with animations on';

  @override
  String get searchNeedsWorkshop => 'This build doesn\'t include the Workshop';

  @override
  String get searchNeedsChat => 'Available with a chat open';

  @override
  String get searchKwTheme => 'appearance,colors,colours,accent,icons';

  @override
  String get searchKwPets => 'pet,pets,companion,whale,overlay';

  @override
  String get searchKwPerformance => 'battery,smooth,lag,lite,full,speed';

  @override
  String get searchKwVoice => 'speech recognition,dictation,microphone,mic,voice,read aloud,voice call,call,TTS,speech';

  @override
  String get searchKwVoiceReading => 'read aloud,reading voice,TTS,voice,Stella,Tide,speech';

  @override
  String get searchKwNotifications => 'alerts,push,banner,sound';

  @override
  String get searchKwReplyPrefs => 'about me,style,tone,instructions,AGENTS.md';

  @override
  String get searchKwSharedLinks => 'links,share,shared,public link';

  @override
  String get searchKwPhone => 'accessibility,automation,tap,control phone';

  @override
  String get searchKwAppRules => 'apps,blocklist,allowlist,deny,app list';

  @override
  String get searchKwDnd => 'dnd,shizuku,sui,root,adb,background';

  @override
  String get searchKwEngine => 'engine,runtime,start,stop,restart,DSH';

  @override
  String get searchKwBackground => 'keep alive,background activity,battery optimization,autostart,killed';

  @override
  String get searchKwSystemAccess =>
      'permissions,grant,overlay,display over other apps,accessibility,background pop-ups,microphone,file access,notification permission,restricted settings';

  @override
  String get searchKwDiagnostics => 'logs,troubleshoot,report,bug,errors';

  @override
  String get searchKwModels => 'model providers,providers,provider,switch model,OpenRouter,ChatGPT,Claude';

  @override
  String get searchKwEngineParams => 'engine settings,advanced,parameters,subagent,commands';

  @override
  String get searchKwSubagent => 'subagent settings,depth,concurrency,subtasks';

  @override
  String get searchKwAgentLoop => 'loop,parallel,tool calls';

  @override
  String get searchKwShell => 'commands,timeout,output,terminal,shell,bash';

  @override
  String get searchKwWebSearch => 'search,internet,browse,api key';

  @override
  String get searchKwGeneral => 'general,web settings';

  @override
  String get searchKwPluginInventory => 'inventory,installed plugins,bundles';

  @override
  String get searchKwPlugins => 'extensions,market,install,marketplace';

  @override
  String get searchKwAllFeatures => 'features,catalog,everything';

  @override
  String get searchKwAccount => 'account,balance,top up,sign in,sign out,api key,usage,DeepSeek';

  @override
  String get searchKwRemote => 'remote,ssh,computer,server,DSH Remote,connect';

  @override
  String get searchKwPermission => 'permissions,approval,don\'t ask,read only,full access,auto-run commands';

  @override
  String get searchKwAgentPresets => 'presets,mode,agent mode';

  @override
  String get searchKwUiMode => 'native,web,web mode,interface';

  @override
  String get searchKwLanguage => 'chinese,english,locale';

  @override
  String get searchKwAutoCommands => 'don\'t ask,auto approve,full access,no confirmation';

  @override
  String get searchKwPhoneFiles => 'storage,files,downloads,photos';

  @override
  String get searchKwVisualReplies => 'charts,cards,visual,options';

  @override
  String get searchKwTextSize => 'font,font size,text size,larger text';

  @override
  String get searchKwTableTint => 'table,tint,header,stripe,row,background';

  @override
  String get searchKwFoldTurns => 'collapse,fold,steps';

  @override
  String get searchKwWebPhoneLayout => 'web phone layout,layout';

  @override
  String get searchKwShareConfig => 'share,export,share code,config';

  @override
  String get searchKwOpenWeb => 'web,browser,web ui';

  @override
  String get searchKwSafeMode => 'safe mode,leave safe mode,troubleshoot';

  @override
  String get searchKwVersion => 'version,about,build';

  @override
  String get searchKwUpdate => 'update,upgrade,new version';

  @override
  String get searchKwUpdateAuto => 'auto update,updates';

  @override
  String get searchKwHelp => 'help,guide,ask ai,how to';

  @override
  String get searchKwCommunity => 'group,forum,feedback,chat group';

  @override
  String get searchKwStar => 'github,star';

  @override
  String get searchKwLicenses => 'license,open source';

  @override
  String get searchKwDarkMode => 'dark,light,dark mode,night,theme,system,appearance';

  @override
  String get searchKwAccent => 'color,colour,accent,palette,wallpaper';

  @override
  String get searchKwTileStyle => 'icon style,tiles';

  @override
  String get searchKwAppIcon => 'launcher icon,icon';

  @override
  String get searchKwPetSize => 'pet size';

  @override
  String get searchKwPetQuiet => 'quiet,pet quiet';

  @override
  String get searchKwPetOutside => 'overlay,floating pet,outside app';

  @override
  String get searchKwPetDisplayWhen => 'pet display,when to show';

  @override
  String get searchKwPetFade => 'fade,dim,transparent,always visible';

  @override
  String get searchKwPetOverlayShows => 'floating companion,room companion,pixel pet,live2d';

  @override
  String get searchKwPetOverlayFraming => 'framing,full body,half body';

  @override
  String get searchKwWorkshop => 'workshop,download pets,download companions,share pets,submit';

  @override
  String get searchKwBlur => 'blur,glass,frosted';

  @override
  String get searchKwAnimations => 'animation,motion,reduce motion';

  @override
  String get searchKwFluidMotion => 'fluid,spring,bounce,glow,smooth';

  @override
  String get searchKwMotionDetails => 'motion details,progressive blur,shimmer,scramble,toolbar';

  @override
  String get searchKwNotifyEnabled => 'notifications on,turn off notifications';

  @override
  String get searchKwNotifyDone => 'reply done,finished';

  @override
  String get searchKwNotifyFailed => 'error,failed,stopped';

  @override
  String get searchKwNotifyApproval => 'approval,waiting for you';

  @override
  String get searchKwNotifyQuestion => 'question,asks you';

  @override
  String get searchKwNotifyLive =>
      'dynamic island,live update,live activity,status bar chip,now bar,live alerts,lock screen progress';

  @override
  String get searchKwNotifySystem => 'sound,banner,lock screen,system';

  @override
  String get searchKwPhoneConfirm => 'don\'t ask,confirm,always ask,no confirmation';

  @override
  String get searchKwPhoneAutoCollapse => 'floating bar,collapse,bubble';

  @override
  String get searchKwPhoneEdgeGlow => 'edge glow,glow,light,effect,border';

  @override
  String get searchKwPhoneSystemIsland => 'island,dynamic island,live updates,floating bar,capsule';

  @override
  String get searchKwPhoneReturn => 'return,come back';

  @override
  String get searchKwPhoneBackgroundGuide => 'background confirmation,return';

  @override
  String get searchKwAutoStart => 'auto start,launch';

  @override
  String get searchKwAutoSafe => 'safe mode,automatic safe mode';

  @override
  String get searchKwEngineReset => 'reset,wipe,restore';

  @override
  String get searchKwEngineUninstall => 'uninstall,remove,free space';

  @override
  String get searchKwWorkspaceRecovery => 'workspace,index,recovery,rescue,missing chats,chats won\'t open';

  @override
  String get searchKwWorkspaceShare => 'workspace sharing,SAF,DocumentsProvider,folder,MT Manager,external access';

  @override
  String get searchKwRootMaintenance => 'rootfs,maintenance mode,repair,libc,SAF,lock startup,chroot';

  @override
  String get searchKwOpenDocumentsUi => 'file manager,mount,SAF,Material Files,MT Manager,DocumentsUI';

  @override
  String get searchKwAddProvider => 'add model,new provider,custom model,base url';

  @override
  String get searchKwSubagentDepth => 'depth,levels';

  @override
  String get searchKwParallelCalls => 'parallel,concurrent calls';

  @override
  String get searchKwCommandTimeout => 'timeout,time limit';

  @override
  String get searchKwWebSearchKey => 'search key,web search key';

  @override
  String get searchKwChatLogUpload => 'privacy,logs,upload logs,telemetry';

  @override
  String get searchKwAddSshHost => 'ssh,add host,connect computer';

  @override
  String get searchKwRemoteAutoConnect => 'auto connect,on launch';

  @override
  String get searchKwPermissionCurrent => 'allow for this chat,this chat';

  @override
  String get searchKwPermissionDefault =>
      'default permission,read only,workspace,full access,auto-run commands,don\'t ask';

  @override
  String get searchSettingsHint => 'Search settings';

  @override
  String get searchSuggestDark => 'Dark mode';

  @override
  String get searchSuggestBackground => 'Background';

  @override
  String get searchSuggestPermission => 'Permissions';

  @override
  String get searchSuggestTextSize => 'Text size';

  @override
  String get searchCommon => 'Common';

  @override
  String get searchRecent => 'Recent';

  @override
  String get searchFeatures => 'Features';

  @override
  String get searchNoResults => 'No matching settings';

  @override
  String searchAskAi(String query) {
    return 'Ask AI: “$query”';
  }

  @override
  String get searchKwPersonalization => 'personalization,preferences,style';

  @override
  String get searchKwInterface => 'native,web,web mode,web app,general';

  @override
  String get searchKwPrivacy => 'privacy,data,logs,sharing,statistics';

  @override
  String get searchKwAbout => 'about,version,update,licenses';

  @override
  String get searchKwPhoneConfirmEntry => 'confirmation,phone control,don\'t ask';

  @override
  String get searchKwWebCodingView => 'coding view,work view,web';

  @override
  String get searchKwWebCollapse => 'work steps,collapse,web';

  @override
  String get searchKwWebBusySend => 'send,queue,while AI works';

  @override
  String get searchKwPluginsMarket => 'plugin market,install plugins,marketplace';

  @override
  String get searchKwUsageStats => 'statistics,stats,usage data,analytics,telemetry,anonymous,privacy,data';

  @override
  String get searchKwQuickPanel => 'swipe,left swipe,shortcuts,gesture,quick panel,quick access';

  @override
  String get searchNeedsSlimShown => 'Put away in Simple mode';

  @override
  String get searchKwSlimMode =>
      'simple,simplify,hide,declutter,too many features,bloat,companion,room,tavern,pet,whale island,community,forum';

  @override
  String get selfUpdateTransport => 'Installation route';

  @override
  String get selfUpdateSystem => 'Normal installation (default)';

  @override
  String get selfUpdateShizuku => 'Shizuku';

  @override
  String get selfUpdateAdb => 'Local ADB';

  @override
  String get selfUpdateSecurityNote =>
      'All routes follow APK signature and system security rules; scans may still run. Root isn’t supported, and failed routes won’t switch automatically.';

  @override
  String get selfUpdateNativeConfirm =>
      'Installs only verified updates for this app, with system confirmation still required. Authorizing Shizuku doesn’t approve installation, and Phone control can stay off.';

  @override
  String get selfUpdateAuthorize => 'Request Shizuku authorization for updates';

  @override
  String get selfUpdateRefresh => 'Refresh transport status';

  @override
  String selfUpdateShizukuStatus(String status) {
    return 'Shizuku: $status';
  }

  @override
  String get selfUpdateReady => 'Authorized';

  @override
  String get selfUpdatePermissionRequired => 'Install, start, and authorize Shizuku first';

  @override
  String get selfUpdateUnsupportedIdentity =>
      'Supports shell UID 2000 only; root and other identities aren’t supported';

  @override
  String get selfUpdateAdbHint =>
      'Uses this phone’s wireless-debugging pairing and connects only on Install—no need to enable Phone control or AI Shell. Pairing codes and ports are never saved or logged.';

  @override
  String get selfUpdatePairing => 'Open Android Shell pairing guidance';

  @override
  String get selfUpdateAdbPaired => 'Local ADB paired';

  @override
  String get selfUpdateAdbNotPaired => 'Local ADB not paired';

  @override
  String get selfUpdatePendingTitle => 'Verifying installation outcome';

  @override
  String get selfUpdatePendingMessage =>
      'Installation may still be running (no auto-retry or route switch). Check system prompts, then refresh the installed status.';

  @override
  String get selfUpdateUnknownTitle => 'Installation outcome unknown';

  @override
  String get selfUpdateUnknownMessage =>
      'A timeout or disconnect doesn’t mean it failed (no auto-retry or route switch). Check the actual installed status first.';

  @override
  String get selfUpdateReadResult => 'Read actual installed state';

  @override
  String get selfUpdateVerifiedTitle => 'Installed version verified';

  @override
  String selfUpdateVerifiedVersion(String version, int code) {
    return 'Verified at $version (build $code).';
  }

  @override
  String get selfUpdateFailedTitle => 'Installation did not complete';

  @override
  String get selfUpdateFailedMessage =>
      'Installation failed. Check the system prompt and error code, then pick an installation route to retry.';

  @override
  String selfUpdateErrorCode(String code) {
    return 'Error code: $code';
  }

  @override
  String get selfUpdateEndWaiting => 'End this wait';

  @override
  String get selfUpdateEndWaitingNote =>
      'Only end waiting once the system is done. This clears our wait state without cancelling the system install or auto-retrying; reinstalling still needs confirmation.';

  @override
  String get backupRecordFailed =>
      'Couldn’t save the restore record locally. Note the conversation ID above and check the target host—don’t import again.';

  @override
  String get backupSearchKeywords => 'backup,restore,migrate,copy conversations,sync';

  @override
  String get backupTitle => 'Conversation backups';

  @override
  String get backupHint =>
      'Save chats to this phone and restore them to any host’s workspace. Restoring creates a new chat without attachments, source files, or cross-chat links.';

  @override
  String get backupCancelled => 'Cancelled. Previously saved backups are still ready to use.';

  @override
  String get backupUnknown =>
      'Restore outcome unknown (won’t auto-retry). Reconnect to the target host to check, or verify there directly.';

  @override
  String backupPartial(String id) {
    return 'The host created a chat (ID: $id), but its history may be incomplete. Check it before importing again.';
  }

  @override
  String backupFailed(String code) {
    return 'Failed ($code). Check your connection or storage and try again.';
  }

  @override
  String backupSaved(int count) {
    return 'Saved $count backups.';
  }

  @override
  String backupSavedCloseFailed(int count) {
    return 'Saved $count backups. The source export session didn’t close cleanly and will release on disconnect or idle.';
  }

  @override
  String backupRestoreConfirm(String title, String workspace) {
    return 'Restore “$title” into “$workspace”? Creates a new chat without overwriting existing history.';
  }

  @override
  String backupRestored(String id) {
    return 'Restored. New conversation: $id';
  }

  @override
  String backupRestoredDetached(String id) {
    return 'Restored, but not linked to the workspace (ID: $id). Find it on the target host—don’t import again.';
  }

  @override
  String get backupOriginalDevice => 'Reconnect with the original Remote device identity to check the result.';

  @override
  String get backupStorageFailed =>
      'Can’t read backups. Check app storage and system keys; existing backups are untouched.';

  @override
  String get backupConnectHost => 'Connect a paired Remote host to back up or restore.';

  @override
  String get backupNoWorkspace => 'Loading host workspaces… Create one on the host if none exist.';

  @override
  String get backupWorkspace => 'Entire workspace';

  @override
  String get backupToPhone => 'Back up to phone';

  @override
  String get backupExportUnsupported => 'This host doesn’t support export yet. Update its Remote plugin.';

  @override
  String get backupImportUnsupported => 'This host doesn’t support restore yet. Update its Remote plugin.';

  @override
  String get backupPending => 'Restores to check';

  @override
  String get backupCheck => 'Check';

  @override
  String get backupAcknowledge => 'Checked on the target';

  @override
  String get backupAcknowledgeConfirm =>
      'Already verified on the target? Clearing this lets you import again manually, which may create a duplicate chat.';

  @override
  String get backupOnPhone => 'Backups on this phone';

  @override
  String get backupEmpty => 'No backups yet. They live only on this phone and are removed if you uninstall the app.';

  @override
  String get backupRestore => 'Restore to current workspace';

  @override
  String get backupDeleteConfirm =>
      'Delete this local backup and its restore records? The chat on your host stays safe.';

  @override
  String get shellDeletePermanently => 'Delete permanently';

  @override
  String get shellDeleteNoUndo => 'Cannot be undone; this is not archive';

  @override
  String get shellDeleteChecking => 'Checking whether this host supports permanent deletion…';

  @override
  String get shellDeleteUnsupported => 'Permanent deletion isn’t supported on this host. Use Archive instead.';

  @override
  String get shellDeleteUnavailable =>
      'Permanent deletion is unavailable. Reconnect or update the host (nothing was archived).';

  @override
  String shellDeleteChatConfirmation(String title) {
    return 'Permanently delete “$title”?';
  }

  @override
  String shellDeleteChatsConfirmation(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Permanently delete $count chats?',
      one: 'Permanently delete 1 chat?',
    );
    return '$_temp0';
  }

  @override
  String get shellDeleteWarning =>
      'Permanently deletes the selected chats and their subagent chats. This can’t be undone.\n\nWorking folders, files, forks, shared attachments, and cloud shares stay intact (remove cloud shares separately). Running or scheduled chats will be skipped.';

  @override
  String get shellDeleteOwnerChanged => 'Host or connection changed. Cancel and start deletion again.';

  @override
  String get shellDeletingChats => 'Deleting chats…';

  @override
  String shellChatsDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Permanently deleted $count chats',
      one: 'Permanently deleted 1 chat',
    );
    return '$_temp0';
  }

  @override
  String shellDeletePartial(int deleted, int failed) {
    String _temp0 = intl.Intl.pluralLogic(
      deleted,
      locale: localeName,
      other: 'Deleted $deleted chats',
      one: 'Deleted 1 chat',
    );
    String _temp1 = intl.Intl.pluralLogic(failed, locale: localeName, other: '$failed failed', one: '1 failed');
    return '$_temp0; $_temp1';
  }

  @override
  String get shellDeleteRunning => 'Stop running work first (including active and scheduled tasks).';

  @override
  String get shellDeleteRelated => 'Blocked by host: this chat still has scheduled tasks.';

  @override
  String get shellDeleteWriterHeld => 'Another process is using this chat. Close it there and retry.';

  @override
  String get shellDeleteNotFound => 'This chat is no longer on the host. Refresh the list.';

  @override
  String get shellDeleteConnectionLost => 'Connection lost—deletion unconfirmed. Refresh the chat list first.';

  @override
  String get shellDeleteArchivePending => 'Archive is pending. Finish or undo it before deleting.';

  @override
  String get shellDeleteInventoryChanged => 'The chat list changed. Refresh and select again.';

  @override
  String get shellDeleteProtocolError => 'Deletion unconfirmed. Refresh the chat list to check.';

  @override
  String get shellDeleteNotAttempted => 'Not deleted yet. Check the chat list and retry.';

  @override
  String get shellDeleteFailed => 'Host couldn’t confirm deletion. Refresh before retrying.';

  @override
  String get setupAppearanceTitle => 'Choose a look';

  @override
  String get setupAppearanceMessage => 'You can change this anytime in Settings';

  @override
  String get setupLightMode => 'Lightweight mode';

  @override
  String get setupCapsulePreparing => 'Preparing runtime';

  @override
  String setupCapsuleProgress(int percent) {
    return 'Runtime $percent%';
  }

  @override
  String setupCapsuleProgressSemantics(int percent) {
    return 'Preparing the runtime, $percent% done';
  }

  @override
  String get setupCapsuleReady => 'Runtime ready';

  @override
  String get setupCapsuleFailed => 'Install failed';

  @override
  String get setupWaitingBody => 'Continues on its own when ready';

  @override
  String get setupNotifyWhenDone => 'We’ll notify you when it’s done';

  @override
  String get setupAwaitSignIn => 'DeepSeek sign-in opens when it’s ready';

  @override
  String get shellApiKeyPrefixWarning => 'DeepSeek keys usually start with sk-. Check it was copied right.';

  @override
  String get shellApiKeyIncompleteWarning => 'This key looks incomplete. Check you copied it all.';

  @override
  String get shellBrowserUrlCopied => 'Couldn’t open your browser. URL copied.';

  @override
  String get shellSaveTryAgain => 'Couldn’t save. Try again.';

  @override
  String get shellApiKeyUpdated => 'API key updated';

  @override
  String get shellReplaceApiKey => 'Replace API key';

  @override
  String get shellEnterApiKey => 'Enter API key';

  @override
  String get shellApiKeyBilling => 'Billed by the DeepSeek platform based on usage';

  @override
  String get shellSaving => 'Saving';

  @override
  String get shellSaveContinue => 'Save and continue';

  @override
  String get shellSetUpLater => 'Set up later';

  @override
  String get shellClearField => 'Clear';

  @override
  String get shellShow => 'Show';

  @override
  String get shellApiKeyEncrypted => 'Encrypted on this phone';

  @override
  String get shellGetApiKey => 'Get API key';

  @override
  String get shellConnectDeepSeek => 'Connect DeepSeek';

  @override
  String get shellConnectDeepSeekMessage => 'Sign in to DeepSeek to start. No API key needed.';

  @override
  String get shellAccountSignInUnsupported => 'This engine doesn’t support account sign-in';

  @override
  String get shellSignInDeepSeek => 'Sign in with DeepSeek';

  @override
  String get shellUseApiKey => 'Use API key';

  @override
  String get shellOtherProviders => 'Other providers';

  @override
  String shellOnboardingStep(int step, int steps) {
    return 'Step $step of $steps';
  }

  @override
  String get shellRuntimeUpdating => 'Updating runtime';

  @override
  String get shellRuntimePreparing => 'Preparing runtime';

  @override
  String get shellRuntimeReady => 'Ready';

  @override
  String get shellRuntimeIncomplete => 'Installation incomplete';

  @override
  String get shellRuntimeFilesKept => 'Your chats and files stay';

  @override
  String get shellRuntimeFirstSetup => 'First setup takes a minute or two';

  @override
  String get shellRuntimeContinuing => 'Continuing shortly';

  @override
  String get shellRuntimeRestoreFailed => 'Couldn’t restore saved content';

  @override
  String get shellRuntimeExtractFailed => 'Couldn’t extract files';

  @override
  String get shellInstallLogs => 'Installation logs';

  @override
  String get shellRuntimeLocalOnly => 'Everything runs on this phone';

  @override
  String get shellRuntimeContinueWithoutKept => 'Continue without restoring';

  @override
  String get shellRuntimeAlmostDone => 'Almost done';

  @override
  String shellRuntimeSecondsRemaining(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'About $count seconds',
      one: 'About 1 second',
    );
    return '$_temp0';
  }

  @override
  String shellRuntimeMinutesRemaining(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'About $count minutes',
      one: 'About 1 minute',
    );
    return '$_temp0';
  }

  @override
  String get shellEngineLogs => 'Engine logs';

  @override
  String get shellWelcomeMessage => 'The DeepSeek agent,\nin your pocket';

  @override
  String get shellGetStarted => 'Start';

  @override
  String get shellOfficialChannelsTitle => 'Download only from official channels';

  @override
  String get shellOfficialChannelsMessage =>
      'Unofficial websites and modified builds posing as DSH Go have appeared and may contain malware. Download only from the official channels below, never from third-party sources.';

  @override
  String get shellOfficialDownloadSection => 'Official download channels';

  @override
  String get shellOfficialGithubRepo => 'GitHub repository';

  @override
  String get shellOfficialWebsite => 'Official website';

  @override
  String shellOfficialAuthorSection(String author) {
    return 'Author profiles · $author';
  }

  @override
  String get shellOfficialChannelsContinue => 'I understand, continue';

  @override
  String get shellUsagePrivacyNotice => 'Use and privacy notice';

  @override
  String get shellUsageTermsTitle => 'Open-source license and use';

  @override
  String get shellUsageTermsBody =>
      'DSH Go is an unofficial open-source app built on DeepSeek Harness (AGPL-3.0). Models, remote hosts, and plugins use their own terms.';

  @override
  String get shellUsageDisclaimerTitle => 'Risks and disclaimer';

  @override
  String get shellUsageDisclaimerBody =>
      'AI can make mistakes. Review key actions before running commands, editing files, or controlling your phone, and grant only needed permissions. Provided as is where permitted by law, without limiting your statutory rights.';

  @override
  String get shellUsagePrivacyTitle => 'Privacy notice';

  @override
  String get shellUsagePrivacyBody =>
      'Running the engine locally doesn’t mean the model is offline. Cloud models, remote hosts, and third-party plugins may send data to those services; features like screen reading may also send screen content to your model.';

  @override
  String get shellUsagePrivacyStats =>
      'Anonymous usage stats are on by default and never include chats, files, or account info. Turn them off in Settings › Privacy & Sharing.';

  @override
  String get shellUsagePrivacyAndroid =>
      'Android still reports basic daily activity even with anonymous stats off. Text recognition and QR pairing use Google ML Kit, which may send its own metrics to Google regardless of this switch.';

  @override
  String get shellSearchChats => 'Search chats';

  @override
  String get shellCollapseChatList => 'Collapse chat list';

  @override
  String get shellExpandChatList => 'Expand chat list';

  @override
  String get shellChatList => 'Chats';

  @override
  String get shellChatDetails => 'Chat details';

  @override
  String get shellCollapseDetails => 'Collapse details';

  @override
  String get shellExpand => 'Expand';

  @override
  String get shellUndo => 'Undo';

  @override
  String shellFolderDeleted(String name) {
    return 'Deleted “$name”';
  }

  @override
  String shellMovedToFolder(String name) {
    return 'Moved to “$name”';
  }

  @override
  String get shellMovedOutOfFolder => 'Moved out of folder';

  @override
  String get shellUnpinFailed => 'Couldn’t unpin. Try again later.';

  @override
  String get shellPinFailed => 'Couldn’t pin. Try again later.';

  @override
  String shellChatsUnpinned(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Unpinned $count chats',
      one: 'Unpinned 1 chat',
    );
    return '$_temp0';
  }

  @override
  String shellChatsPinned(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Pinned $count chats',
      one: 'Pinned 1 chat',
    );
    return '$_temp0';
  }

  @override
  String get shellArchiveFailed => 'Couldn’t archive. Try again later.';

  @override
  String shellChatsStoppedArchived(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Stopped and archived $count chats',
      one: 'Stopped and archived 1 chat',
    );
    return '$_temp0';
  }

  @override
  String shellChatsArchived(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Archived $count chats',
      one: 'Archived 1 chat',
    );
    return '$_temp0';
  }

  @override
  String shellFilterLabel(String label) {
    return 'Filter: $label';
  }

  @override
  String get shellFolders => 'Folders';

  @override
  String get shellNoRunningChats => 'No running chats';

  @override
  String get shellNoPendingChats => 'No chats need approval';

  @override
  String get shellNoUnreadChats => 'No unread chats';

  @override
  String get shellNoChatsYet => 'No chats yet';

  @override
  String shellFolderLabel(String name) {
    return 'Folder “$name”';
  }

  @override
  String shellFolderChatCount(String name, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Folder “$name”, $count chats',
      one: 'Folder “$name”, 1 chat',
    );
    return '$_temp0';
  }

  @override
  String get shellSort => 'Sort';

  @override
  String get shellRecentActivity => 'Recent activity';

  @override
  String get shellCreatedTime => 'Date created';

  @override
  String get shellNewFolder => 'New folder';

  @override
  String get shellManageFolders => 'Manage folders';

  @override
  String get shellMultiSelect => 'Select';

  @override
  String get shellFolderNameExists => 'A folder with this name already exists';

  @override
  String get shellEditFolder => 'Edit folder';

  @override
  String get shellFolderMark => 'Mark';

  @override
  String shellFolderColor(int number) {
    return 'Color $number';
  }

  @override
  String get shellMoveToFolder => 'Move to folder';

  @override
  String get shellMoveOutOfFolder => 'Move out of folder';

  @override
  String get shellDeleteFolder => 'Delete folder';

  @override
  String get shellDragToReorder => 'Drag to reorder';

  @override
  String get shellSelectChats => 'Select chats';

  @override
  String shellSelectedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count selected', one: '1 selected');
    return '$_temp0';
  }

  @override
  String get shellDeselectAll => 'Deselect all';

  @override
  String get shellSelectAll => 'Select all';

  @override
  String get shellUnpin => 'Unpin';

  @override
  String get shellArchive => 'Archive';

  @override
  String get shellCurrentlyRunning => 'Running';

  @override
  String get shellUnread => 'Unread';

  @override
  String get shellPinned => 'Pinned';

  @override
  String get shellEngineNotRunning => 'Engine isn’t running';

  @override
  String shellHostNotConnected(String name) {
    return 'Not connected to “$name” yet';
  }

  @override
  String get shellSearchAfterConnecting => 'Connect to search';

  @override
  String get shellChatsLoadFailed => 'Couldn’t load chats';

  @override
  String shellSearchHostChats(String name) {
    return 'Search chats on “$name”';
  }

  @override
  String get shellSearchTitlesHint => 'Search titles, including archived chats';

  @override
  String get shellSearchContentHint => 'Search titles and content, including archived chats';

  @override
  String get shellLoadingChatsEllipsis => 'Loading chats…';

  @override
  String get shellNoMatchingChats => 'No matching chats';

  @override
  String get shellSearchDifferentKeywords => 'Try another keyword, or separate words with spaces';

  @override
  String get shellArchived => 'Archived';

  @override
  String get shellRestoreBeforeOpening => 'Restore this archived chat to open it';

  @override
  String get shellRestoreAndOpen => 'Restore and open';

  @override
  String get shellRestoreFailed => 'Couldn’t restore. Try again later.';

  @override
  String get shellSearchingMessages => 'Searching message content…';

  @override
  String get shellHostTitleSearchOnly => 'This host only supports title search';

  @override
  String get shellContentSearchFailed => 'Couldn’t search content. Showing title matches only.';

  @override
  String get shellContentSearchLimit => 'Content search shows the 20 most relevant chats';

  @override
  String get shellMoveToOtherFolder => 'Move to another folder';

  @override
  String get shellArchiveStopsTurn => 'The current turn will stop';

  @override
  String get shellRenameFailed => 'Couldn’t rename. Try again later.';

  @override
  String shellChatStoppedArchived(String title) {
    return 'Stopped and archived “$title”';
  }

  @override
  String shellChatArchived(String title) {
    return 'Archived “$title”';
  }

  @override
  String get shellRenameChat => 'Rename chat';

  @override
  String get shellChatTitle => 'Chat title';

  @override
  String shellUnreadCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count unread', one: '1 unread');
    return '$_temp0';
  }

  @override
  String get shellLoadingChats => 'Loading chats';

  @override
  String get shellWorkspaceNoChats => 'No chats here yet';

  @override
  String get shellWorkspaceNewChatsHint => 'New chats start here. Earlier ones stay put — find them in All chats.';

  @override
  String get shellNewChatsHint => 'New chats appear here';

  @override
  String get shellEngineStarting => 'Engine is starting';

  @override
  String get shellChatsAfterStarting => 'Your chats appear once it starts';

  @override
  String get shellStartEngine => 'Start engine';

  @override
  String get shellEngineStatusHint => 'View status in “Engine”';

  @override
  String shellHostUnreachable(String name) {
    return 'Can’t reach “$name”';
  }

  @override
  String shellHostReconnecting(String name) {
    return 'Reconnecting to “$name”…';
  }

  @override
  String get shellRetryNow => 'Retry now';

  @override
  String shellHostConnecting(String name) {
    return 'Connecting to “$name”…';
  }

  @override
  String get shellHostChatsAfterConnecting => 'This host’s chats appear once connected';

  @override
  String shellCurrentHostLabel(String name, String view) {
    return 'Current host: $name, $view. Switch host';
  }

  @override
  String get shellChatGone => 'This chat is gone';

  @override
  String get shellAccentMist => 'Mist';

  @override
  String get shellAccentDaiqing => 'Teal';

  @override
  String get shellAccentDusk => 'Dusk';

  @override
  String get shellAccentTurquoise => 'Aqua';

  @override
  String get shellAccentAmber => 'Amber';

  @override
  String get shellAccentGraphite => 'Slate';

  @override
  String get shellHideTurnFooter => 'Turn footer';

  @override
  String get shellHideTokenCount => 'Token count';

  @override
  String get shellHideReasoning => 'Thinking';

  @override
  String get shellHideActivityStrip => 'Activity strip';

  @override
  String get shellHideWhaleTail => 'Whale tail';

  @override
  String get shellHideTodoPill => 'To-do bar';

  @override
  String get shellHideGoalBar => 'Goal bar';

  @override
  String get shellToday => 'Today';

  @override
  String get shellThisWeek => 'This week';

  @override
  String get shellEarlier => 'Earlier';

  @override
  String get shellSeatNative => 'Native';

  @override
  String get shellSeatIsland => 'Embedded Web';

  @override
  String get shellSeatWeb => 'Open in DSH Web';

  @override
  String get shellPlugins => 'Plugins';

  @override
  String get shellHeaderActions => 'Header buttons';

  @override
  String get shellAllHidden => 'All hidden';

  @override
  String shellSettingCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count items', one: '1 item');
    return '$_temp0';
  }

  @override
  String get shellQuickActions => 'Quick actions';

  @override
  String get shellSuggestionCards => 'Suggestion cards';

  @override
  String shellSuggestionCardCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count cards', one: '1 card');
    return '$_temp0';
  }

  @override
  String get shellDrawerGroups => 'Drawer groups';

  @override
  String get shellDrawerSort => 'Drawer sort order';

  @override
  String get shellDrawerFilter => 'Drawer filter';

  @override
  String get shellPending => 'Pending';

  @override
  String get shellAll => 'All';

  @override
  String get shellDensity => 'Density';

  @override
  String get shellCompact => 'Compact';

  @override
  String get shellSpacious => 'Spacious';

  @override
  String get shellThemeMode => 'Appearance mode';

  @override
  String get shellAccentColor => 'Accent color';

  @override
  String get shellPet => 'Pet';

  @override
  String get shellConfigured => 'Set';

  @override
  String get shellShortcuts => 'Keyboard shortcuts';

  @override
  String get shellConfigFileTooLarge => 'File exceeds 64 KiB';

  @override
  String get shellConfigRootNotObject => 'Top level must be an object';

  @override
  String get shellConfigVersionMissing => 'Missing version';

  @override
  String get shellConfigVersionNotInt => 'version must be an integer';

  @override
  String get shellConfigVersionTooLow => 'version starts at 1';

  @override
  String shellConfigVersionTooHigh(int version) {
    return 'Update the app to use version $version';
  }

  @override
  String get shellConfigNotObject => 'Expected an object';

  @override
  String get shellConfigNotArray => 'Expected an array';

  @override
  String get shellConfigNotString => 'Expected a string';

  @override
  String get shellConfigNotBool => 'Expected true or false';

  @override
  String get shellConfigEmpty => 'Can’t be empty';

  @override
  String get shellConfigUnknownKey => 'Unknown key, ignored';

  @override
  String get shellConfigDuplicateKey => 'Duplicate key, only the last one applies';

  @override
  String get shellConfigDuplicateItem => 'Duplicate, ignored';

  @override
  String shellConfigMissing(String key) {
    return 'Missing $key';
  }

  @override
  String shellConfigTruncated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Exceeds $count characters, truncated',
      one: 'Exceeds 1 character, truncated',
    );
    return '$_temp0';
  }

  @override
  String shellConfigTooLong(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Exceeds $count characters',
      one: 'Exceeds 1 character',
    );
    return '$_temp0';
  }

  @override
  String shellConfigTooMany(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Up to $count items, extras ignored',
      one: 'Up to 1 item, extras ignored',
    );
    return '$_temp0';
  }

  @override
  String get shellConfigValueNoun => 'value';

  @override
  String shellConfigUnsupportedValue(String noun, String value) {
    return 'Unsupported $noun “$value”';
  }

  @override
  String get shellConfigHeaderItem => 'Expected a button ID or object';

  @override
  String get shellConfigHeaderId => 'IDs can use letters, numbers, and -, starting with a lowercase letter';

  @override
  String get shellConfigIdTaken => 'Duplicate ID';

  @override
  String get shellConfigCommandSlash => 'Command names don’t include /, removed';

  @override
  String get shellConfigCommandName => 'Command names can only use letters, numbers, and : . _ -';

  @override
  String get shellConfigNoNewline => 'Line breaks aren’t allowed';

  @override
  String get shellConfigHttpsOnly => 'Only HTTPS links are supported';

  @override
  String get shellConfigBadUrl => 'Invalid link format';

  @override
  String get shellConfigAccentFormat => 'Use #RRGGBB for colors';

  @override
  String get shellConfigAccentBoth => 'Choose either this or accentPreset; accentPreset used';

  @override
  String get shellConfigPetId => 'IDs can only use lowercase letters, numbers, and -';

  @override
  String get shellConfigKeysFormat => 'Invalid format, for example ctrl+k';

  @override
  String get shellConfigSystemKey => 'System keys aren’t allowed';

  @override
  String get shellConfigNeedModifier => 'Include ctrl or alt';

  @override
  String get shellConfigReservedKey => 'Used by the system or keyboard';

  @override
  String shellConfigDuplicateShortcut(String pointer) {
    return 'Duplicates $pointer';
  }

  @override
  String get shellConfigSlotName => 'Invalid slot name format';

  @override
  String get shellConfigUnknownSlot => 'This slot isn’t in DSH yet, kept for later';

  @override
  String get shellConfigUnseatableSlot => 'Plugins aren’t supported here';

  @override
  String get shellConfigPackageName => 'Invalid package name format';

  @override
  String get shellConfigActionNoun => 'action';

  @override
  String get shellConfigPageNoun => 'page';

  @override
  String get shellConfigButtonNoun => 'button';

  @override
  String get shellConfigIconNoun => 'icon';

  @override
  String get shellConfigNotTextFile => 'Not a text file';

  @override
  String shellJsonPosition(int line, int column, String reason) {
    return 'Line $line, column $column: $reason';
  }

  @override
  String get shellJsonEmptyFile => 'File is empty';

  @override
  String get shellJsonExtraContent => 'Extra content at the end';

  @override
  String get shellJsonIncompleteFile => 'File is incomplete';

  @override
  String get shellJsonCommentsUnsupported => 'Comments aren’t supported';

  @override
  String get shellJsonDoubleQuotes => 'Strings need double quotes';

  @override
  String get shellJsonMissingValue => 'Missing a value here';

  @override
  String shellJsonUnknownContent(String value) {
    return 'Unrecognized content “$value”';
  }

  @override
  String get shellJsonTooDeep => 'Nesting is too deep';

  @override
  String get shellJsonExtraComma => 'Extra comma';

  @override
  String get shellJsonQuotedKey => 'Keys need double quotes';

  @override
  String get shellJsonExpectedKey => 'Expected a key here';

  @override
  String get shellJsonMissingColon => 'Missing a colon after the key';

  @override
  String get shellJsonMissingComma => 'Missing a comma here';

  @override
  String shellJsonUnexpectedContent(String value) {
    return 'Unexpected “$value” here';
  }

  @override
  String get shellJsonUnterminatedString => 'Unterminated string';

  @override
  String get shellJsonBadEscape => 'Invalid string escape';

  @override
  String get shellJsonStringNewline => 'Strings can’t contain literal line breaks';

  @override
  String get shellJsonControlCharacter => 'String contains a control character';

  @override
  String get shellJsonBadNumber => 'Invalid number format';

  @override
  String shellSkillInstallPrompt(String skill) {
    return 'Install the DSH Go interface skill $skill on this host:';
  }

  @override
  String shellSkillInstallDirectory(String skill) {
    return '1. Create the target folder `\$DSH_HOME/skills/$skill/` if needed (or `~/.dsh/skills/$skill/` if DSH_HOME isn’t set).';
  }

  @override
  String get shellSkillInstallFiles =>
      '2. Write each file below at its given relative path, keeping the contents exactly as provided.';

  @override
  String get shellSkillInstallConfirm => '4. Tell me when it’s installed.';

  @override
  String shellSkillInstallFile(String path) {
    return 'File `$path`:';
  }

  @override
  String get shellFromUiJson => 'From ui.json';

  @override
  String get shellViewSource => 'View source';

  @override
  String get shellSourcePosition => 'Location';

  @override
  String get shellRestoreDefaults => 'Reset to default';

  @override
  String get shellConfigNotApplied => 'Not applied';

  @override
  String shellConfigDroppedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count issues not applied',
      one: '1 issue not applied',
    );
    return '$_temp0';
  }

  @override
  String shellConfigAppliedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Applied $count items',
      one: 'Applied 1 item',
    );
    return '$_temp0';
  }

  @override
  String get shellInterfaceConfig => 'UI config';

  @override
  String get shellSkillNotInstalled => 'Skill not installed';

  @override
  String get shellInstallInterfaceSkill => 'Install interface skill';

  @override
  String get shellInstallInterfaceSkillMessage => 'Once installed, just tell AI how to tweak the interface';

  @override
  String get shellNoUiJson => 'No ui.json';

  @override
  String get shellConfigUsingPrevious => 'Not applied — keeping previous config';

  @override
  String get shellConfigDroppedHeading => 'Not applied';

  @override
  String get shellConfigNotesHeading => 'Warnings';

  @override
  String get shellConfigAppliedHeading => 'Applied';

  @override
  String shellConfigValueOptions(String noun, String value, String options) {
    return 'Unsupported $noun “$value”, options: $options';
  }

  @override
  String get shellListSeparator => ', ';

  @override
  String shellSkillInstallCheck(String command) {
    return '3. Run $command after writing the files. If it runs, installation is complete (a message about ui.json not existing yet is normal).';
  }

  @override
  String get shellSemanticsSeparator => ', ';

  @override
  String shellChatsArchivedPartial(int count, int failed) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Archived $count chats',
      one: 'Archived 1 chat',
    );
    String _temp1 = intl.Intl.pluralLogic(
      failed,
      locale: localeName,
      other: 'couldn’t archive $failed chats',
      one: 'couldn’t archive 1 chat',
    );
    return '$_temp0; $_temp1';
  }

  @override
  String get shellPanelOverview => 'Info';

  @override
  String get shellPanelWorkspace => 'Workspace';

  @override
  String get shellPanelModel => 'Model';

  @override
  String get shellPanelHost => 'Host';

  @override
  String get shellPanelOpenFull => 'Open full page';

  @override
  String get shellPanelNoPlugins => 'No plugin panels for this chat yet';

  @override
  String shellPanelTokensUsed(String tokens) {
    return '$tokens tokens used';
  }

  @override
  String shellPanelMore(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count more', one: '1 more');
    return '$_temp0';
  }

  @override
  String shellPanelTodosLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count more to-dos', one: '1 more to-do');
    return '$_temp0';
  }

  @override
  String get shellQuickPanel => 'Shortcuts';

  @override
  String shellQuickPanelHint(String path) {
    return 'Change these in $path';
  }

  @override
  String get autoResumeTitle => 'After the restart';

  @override
  String autoResumeWaiting(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'The host restarted with $count sessions mid-task',
      one: 'The host restarted with 1 session mid-task',
    );
    return '$_temp0';
  }

  @override
  String get autoResumeWaitingBody => 'Pick them up and DSH carries on where it stopped';

  @override
  String autoResumeMoving(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Bringing $count sessions back',
      one: 'Bringing 1 session back',
    );
    return '$_temp0';
  }

  @override
  String get autoResumeMovingBody => 'You’ll see here when they’re back';

  @override
  String get autoResumeSettled => 'Recovery after the restart is done';

  @override
  String autoResumeSettledBody(int resumed, int failed) {
    return '$resumed picked up, $failed couldn’t be recovered';
  }

  @override
  String get autoResumeAll => 'Resume all';

  @override
  String get autoResumeDetails => 'Details';

  @override
  String get autoResumeClear => 'Got it';

  @override
  String get autoResumeFailed => 'That didn’t go through. Try again';

  @override
  String get autoResumeNothing => 'Nothing to recover right now';

  @override
  String autoResumeSheetHint(int limit) {
    return 'These sessions were mid-task when the host restarted. Choose which to pick up, up to $limit at a time; the rest are let go.';
  }

  @override
  String get autoResumeSheetSettled => 'How each session came back after the restart.';

  @override
  String get autoResumeGroupWaiting => 'Waiting for you';

  @override
  String get autoResumeGroupNow => 'This time';

  @override
  String get autoResumeGroupEarlier => 'Earlier';

  @override
  String get autoResumeLetGo => 'Let them go';

  @override
  String autoResumeChosen(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Resume $count', one: 'Resume 1');
    return '$_temp0';
  }

  @override
  String get autoResumeQueued => 'Queued';

  @override
  String get autoResumeResuming => 'Resuming';

  @override
  String get autoResumeResumed => 'Picked up';

  @override
  String get autoResumeUnflushed => 'Back, though its last output may not have been saved';

  @override
  String get autoResumeFailedItem => 'Couldn’t be recovered';

  @override
  String get autoResumeUntitled => 'Untitled session';

  @override
  String get slimTitle => 'Simple mode';

  @override
  String get slimFooter =>
      'Only what\'s on shows up; anything off leaves the drawer, Settings and the tips. Its data stays, and it comes back when you turn it on. Putting the companion room away also turns off Stay with me.';

  @override
  String slimInterfaceValue(String mode) {
    return '$mode · Simple';
  }

  @override
  String get slimPets => 'Pet';

  @override
  String get slimWhaleIsland => 'Whale Island card';

  @override
  String get slimCompanionDetail => 'Someone to talk to who remembers you';

  @override
  String get slimTavernDetail => 'Import a character card and start a story';

  @override
  String get slimPetsDetail => 'The little pet keeping you company in chats';

  @override
  String get slimWhaleIslandDetail => 'A one-of-a-kind 3D island, just yours';

  @override
  String get slimCommunityDetail => 'The forum and the groups';

  @override
  String get slimStepTitle => 'Keep it simple?';

  @override
  String get slimStepMessage =>
      'DSH Go does a lot. Put away what you won\'t use; change it anytime in Settings › Interface.';

  @override
  String get slimStepFull => 'Everything';

  @override
  String get slimStepFullDetail => 'Every feature stays';

  @override
  String get slimStepSlimDetail => 'Leave out what you won\'t use';

  @override
  String get slimPickTitle => 'What won\'t you use?';

  @override
  String get slimPickMessage =>
      'Ticked ones are put away with their data kept. Bring them back anytime in Settings › Interface.';

  @override
  String get slimPickConfirm => 'Put these away';

  @override
  String get porchTab => 'Porch';

  @override
  String get porchTitle => 'Porch';

  @override
  String porchPulse(int online, int today) {
    final intl.NumberFormat onlineNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String onlineString = onlineNumberFormat.format(online);
    final intl.NumberFormat todayNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String todayString = todayNumberFormat.format(today);

    return '$onlineString in tune now · $todayString by the sea today';
  }

  @override
  String get porchPulseHidden => 'Diving · neighbors can\'t find your home for now';

  @override
  String get porchCardSection => 'Outfit card';

  @override
  String get porchCardHint => 'Neighbors see only what\'s on this card';

  @override
  String get porchCardPending => 'Not at the post office yet; it goes out once you\'re online';

  @override
  String get porchCardDraftBadge => 'Draft';

  @override
  String get porchCardDrafting => 'She\'s picking what to wear…';

  @override
  String get porchCardRedraft => 'Try another';

  @override
  String get porchCardWear => 'Wear this out';

  @override
  String get porchCardStart => 'Draft one for her';

  @override
  String get porchCardStartBody =>
      'Written from her name and persona only — never her memory or chats. Nothing goes out until you confirm.';

  @override
  String porchCardOwnerLine(String owner) {
    return '$owner\'s companion';
  }

  @override
  String get porchCardShowCode => 'Pairing code';

  @override
  String get porchCardTapToEdit => 'Tap anything to edit it';

  @override
  String get porchStampVisitor => 'VISITOR';

  @override
  String porchStampSerial(String serial) {
    return 'NO. $serial';
  }

  @override
  String get porchEditName => 'Her name';

  @override
  String get porchEditOwner => 'What neighbors call you';

  @override
  String get porchEditPersona => 'One line about her';

  @override
  String get porchEditTags => 'Interests';

  @override
  String get porchEditTagsHint => 'Separate with spaces, up to 3';

  @override
  String get porchEditGreeting => 'Greeting at the door';

  @override
  String get porchEditDone => 'Done';

  @override
  String get porchInbox => 'Mailbox';

  @override
  String get porchInboxEmpty =>
      'No letters yet. Once you have neighbors, their companions drop by and leave a postcard.';

  @override
  String porchInboxAll(int count) {
    return 'All $count';
  }

  @override
  String get porchJournal => 'Journal';

  @override
  String get porchJournalEmpty => 'Postcards you keep will live here.';

  @override
  String porchPostcardCame(String fish) {
    return '$fish came by';
  }

  @override
  String porchPostcardWent(String fish, String owner) {
    return '$fish visited $owner\'s';
  }

  @override
  String porchPostcardVisitedHome(String guest, String host) {
    return '$guest visited $host\'s home';
  }

  @override
  String porchPostcardVisitedYou(String guest) {
    return '$guest came to visit you';
  }

  @override
  String get porchPostcardTo => 'To';

  @override
  String get porchPostcardFrom => 'From';

  @override
  String get porchPostcardGifts => 'Gifts exchanged';

  @override
  String porchPostcardTranscript(int count) {
    return 'Read their conversation · $count lines';
  }

  @override
  String get porchPostcardTranscriptHide => 'Hide the conversation';

  @override
  String get porchPostcardIsland => 'Visit their island';

  @override
  String get porchPostcardKeep => 'Keep in journal';

  @override
  String get porchPostcardKept => 'In your journal';

  @override
  String get porchPostcardReturn => 'Send her back to visit';

  @override
  String get porchPostmarkTown => 'WHALE POST';

  @override
  String get porchNeighbors => 'Neighbors';

  @override
  String get porchNeighborsEmpty =>
      'No neighbors yet. Send a friend your pairing code — one scan and you\'re neighbors.';

  @override
  String get porchPair => 'Add a neighbor';

  @override
  String get porchVisit => 'Visit';

  @override
  String get porchVisitingNow => 'She\'s here';

  @override
  String porchNeighborOwner(String owner) {
    return '$owner\'s';
  }

  @override
  String porchNeighborSince(String date) {
    return 'Neighbors since $date';
  }

  @override
  String porchNeighborLastVisit(String date) {
    return 'Last visit: $date';
  }

  @override
  String get porchNeighborRemove => 'Unpair';

  @override
  String porchNeighborRemoveBody(String fish) {
    return 'Unpair from $fish? Postcards in your journal stay.';
  }

  @override
  String get porchNeighborBlock => 'Unpair and block';

  @override
  String get porchVisitTitle => 'Pack a little bag';

  @override
  String porchVisitTo(String owner, String fish) {
    return 'Off to see $fish at $owner\'s';
  }

  @override
  String get porchVisitGiftLabel => 'Bring a little gift';

  @override
  String get porchGiftTea => 'Hot tea';

  @override
  String get porchGiftPebble => 'Rain pebble';

  @override
  String get porchGiftBookmark => 'Bookmark';

  @override
  String get porchGiftShell => 'Glowing shell';

  @override
  String get porchGiftNone => 'Just stroll';

  @override
  String get porchVisitNoteLabel => 'A word to pass along';

  @override
  String get porchVisitNoteHint => 'Optional — she\'ll improvise';

  @override
  String get porchVisitGo => 'Set off';

  @override
  String get porchVisitCost => 'Her trips and the neighbors she hosts both use your model quota.';

  @override
  String porchAwayStatus(String owner) {
    return 'Visiting $owner\'s';
  }

  @override
  String get porchHomecomingOpen => 'See the postcard';

  @override
  String get porchPairTitle => 'Pair';

  @override
  String get porchPairMine => 'My code';

  @override
  String get porchPairScan => 'Scan';

  @override
  String porchPairExpiry(int minutes) {
    return 'Valid for $minutes min · share it with several friends';
  }

  @override
  String porchPairArrived(String names) {
    return 'New neighbors: $names';
  }

  @override
  String get porchNeighborSearch => 'Find a neighbor by name, owner or tag';

  @override
  String porchNeighborSearchEmpty(String query) {
    return 'No neighbor matches “$query”';
  }

  @override
  String get porchNeighborPin => 'Pin';

  @override
  String get porchNeighborUnpin => 'Unpin';

  @override
  String get porchNeighborPinned => 'Pinned';

  @override
  String get porchNeighborUnpinned => 'Unpinned';

  @override
  String get porchPairCopy => 'Copy link';

  @override
  String get porchPairCopied => 'Copied — send it to a friend';

  @override
  String get porchPairPasteHint => 'Or paste a link a friend sent';

  @override
  String get porchPairPasteGo => 'Pair';

  @override
  String porchPairDone(String fish) {
    return 'You and $fish are neighbors now';
  }

  @override
  String get porchPairNeedsCard => 'Dress her in an outfit card first, so neighbors know who she is.';

  @override
  String get porchPairIncoming => 'A pairing code arrived';

  @override
  String get porchPairIncomingBody => 'Once paired, your companions can visit each other and send postcards.';

  @override
  String get porchPairNeedsCardFirst =>
      'First make her an outfit card on the porch of the companion room, then open this link again.';

  @override
  String get porchSettings => 'Pace & privacy';

  @override
  String get porchPace => 'Visit pace';

  @override
  String get porchPaceAuto => 'How often she goes out on her own';

  @override
  String get porchPaceManual => 'Only when I send her';

  @override
  String get porchPaceDaily => 'Every day';

  @override
  String get porchPaceEvery3 => 'Every 3 days';

  @override
  String get porchPaceWeekly => 'Every week';

  @override
  String get porchPaceCustom => 'Custom';

  @override
  String porchPaceEveryDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(days, locale: localeName, other: 'Every $days days', one: 'Every day');
    return '$_temp0';
  }

  @override
  String get porchPaceCap => 'Most visits to one neighbor a day';

  @override
  String get porchPaceCapNone => 'No limit';

  @override
  String porchPaceCapTimes(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count times', one: 'Once');
    return '$_temp0';
  }

  @override
  String get porchPaceNote =>
      'On her own, she picks the neighbor she hasn\'t seen the longest and brings something on a whim.';

  @override
  String get porchSharePulse => 'Count me in the pulse';

  @override
  String get porchSharePulseHint => 'One anonymous heartbeat, renewed daily, no IP kept';

  @override
  String get porchHidden => 'Dive out of sight';

  @override
  String get porchHiddenHint => 'Takes down your card and stops the heartbeat; your journal stays';

  @override
  String get porchFailOffline => 'Can\'t reach the surface — try again later';

  @override
  String get porchFailInviteInvalid => 'That isn\'t a pairing code';

  @override
  String get porchFailInviteExpired => 'This code has expired — ask your friend for a new one';

  @override
  String get porchFailInviteUsed => 'This code was already used';

  @override
  String get porchFailAlreadyNeighbors => 'You\'re already neighbors';

  @override
  String get porchFailOwnInvite => 'That\'s your own code';

  @override
  String get porchFailPrivateText => 'The card seems to hold something private — edit it first';

  @override
  String get porchFailDailyCap => 'She\'s already visited them today';

  @override
  String get porchFailOuting => 'She isn\'t back yet';

  @override
  String get porchFailNeighborGone => 'They\'re diving out of sight for now';

  @override
  String get porchFailNoModel => 'Set up a model in Settings first, so she can go out';

  @override
  String get porchFailRateLimited => 'Too many tries — rest a bit';

  @override
  String get porchFailVisit => 'She turned back halfway; try again a little later';

  @override
  String get porchFailDraft => 'She couldn\'t finish it this time. Try again, or pick another model';

  @override
  String porchPairWaiting(String fish) {
    return 'Sent to $fish';
  }

  @override
  String get porchPairWaitingBody => 'They\'ll answer next time they open DSH Go, then show up under Neighbors';

  @override
  String get porchPairRefused => 'That didn\'t go through';

  @override
  String get porchPairRefusedInvalid => 'They didn\'t recognize this code — ask your friend for a new one';

  @override
  String get porchPairScanAgain => 'Scan another';

  @override
  String get porchPairGotIt => 'Got it';

  @override
  String get porchPendingWaiting => 'Waiting for them';

  @override
  String get porchPendingWithdraw => 'Withdraw';

  @override
  String get porchVisitNow => 'Visiting now';

  @override
  String porchVisitWaiting(String name) {
    return 'Waiting for $name to reply…';
  }

  @override
  String porchVisitThinking(String name) {
    return '$name is thinking what to say…';
  }

  @override
  String porchVisitJournal(String name) {
    return '$name is writing it up…';
  }

  @override
  String get porchVisitStalled => 'A line didn\'t come out during a visit';

  @override
  String get porchReceiveGuests => 'She hosts visitors herself';

  @override
  String get porchReceiveGuestsHint => 'When a neighbor visits, she answers in her own words';

  @override
  String get porchHostCap => 'Hosts in person, per day';

  @override
  String get porchHostCapNote =>
      'Guests past the limit still come by; their own companion finishes the visit on their side, on their quota.';

  @override
  String get porchShareMemories => 'She may talk about your days together';

  @override
  String get porchShareMemoriesHint => 'She shares one recent moment, minus private details';

  @override
  String get speechReadAloud => 'Read aloud';

  @override
  String get speechReadAloudStop => 'Stop reading';

  @override
  String get speechReadSection => 'Read aloud';

  @override
  String get speechReadFooter => 'Used by the read-aloud key under replies, the companion room and voice calls.';

  @override
  String get speechVoiceTitle => 'Reading voice';

  @override
  String get speechVoiceHello => 'Hello, this is the reading voice.';

  @override
  String get speechVoiceDeepseek => 'DeepSeek';

  @override
  String get speechVoiceDeepseekHint =>
      'Bills your DeepSeek account first, falling back to your API key in Settings. No setup needed';

  @override
  String get speechVoiceDeepseekFooter =>
      'Billed per character read (see the DeepSeek platform for pricing). Code blocks, tables, and links are skipped.';

  @override
  String get speechVoiceStella => 'Stella (female)';

  @override
  String get speechVoiceTide => 'Tide (male)';

  @override
  String get speechVoiceStellaShort => 'Stella';

  @override
  String get speechVoiceTideShort => 'Tide';

  @override
  String get speechVoiceFollow => 'Same as read aloud';

  @override
  String get speechVoiceFollowHint => 'Uses the voice in Settings › Voice';

  @override
  String get speechNotSetUp => 'No reading voice set—check Settings › Voice';

  @override
  String get speechNoCredential => 'Sign in to DeepSeek or add an API key in Settings first';

  @override
  String get speechAccountUnusable => 'Your DeepSeek account can\'t use voice directly.\nAdd an API key in Settings.';

  @override
  String get speechSignIn =>
      'DeepSeek account can\'t use speech (sign-in expired or API key required). Sign in again or add an API key';

  @override
  String get speechUnauthorized => 'The DeepSeek API key was refused. Check it in Settings';

  @override
  String get speechBalance => 'Not enough DeepSeek balance';

  @override
  String get speechRateLimited => 'Too many requests. Try again shortly';

  @override
  String get speechNothingToRead => 'This reply has no text to read';

  @override
  String get speechNotHeard => 'Didn\'t catch that. Say it again';

  @override
  String get speechTooLong => 'That recording is too long. Try shorter parts';

  @override
  String get speechBusy => 'The speech service is busy. Try again shortly';

  @override
  String get speechNetwork => 'Can\'t reach the speech service. Check the network';

  @override
  String get speechReadFailed => 'Couldn\'t read it aloud';

  @override
  String get speechListenFailed => 'Couldn\'t recognize it';

  @override
  String get speechCloudNotice => 'Audio is sent to DeepSeek. Switch to the voice model to keep it on-device.';

  @override
  String get speechCloudNotSetUp => 'No cloud recognition service is set up';

  @override
  String get speechCallTile => 'Voice call';

  @override
  String get speechCallSection => 'Voice calls';

  @override
  String get speechCallFooter =>
      'In a call, pause after you speak and it is sent; the answer is read while it is written.';

  @override
  String get speechCallBargeIn => 'Interrupt by speaking';

  @override
  String get speechCallBargeInHint =>
      'When you speak over the AI it goes quiet; a “yeah” lets it go on, anything else stops it';

  @override
  String get speechCallSpoken => 'Spoken answers';

  @override
  String get speechCallSpokenHint => 'The call\'s first message asks for short, conversational answers';

  @override
  String get speechCallSpeaker => 'Speakerphone by default';

  @override
  String get speechCallSpeakerHint => 'Headphones always win when connected';

  @override
  String get speechCallHint =>
      '(This is a voice call; what I say comes through speech recognition. Please answer briefly and conversationally, without Markdown, lists, tables or code blocks.)';

  @override
  String speechCallCutNote(String heard) {
    return '(I cut you off at “$heard”; I didn\'t hear the rest.)';
  }

  @override
  String get speechCallCutEarly => '(I cut you off before you said anything; I didn\'t hear that answer.)';

  @override
  String get speechCallCue => 'Thinking sound';

  @override
  String get speechCallCueHint => 'A soft chime when an answer is slow to start';

  @override
  String get speechCallBackground => 'Keep call in background';

  @override
  String get speechCallBackgroundHint =>
      'Keep talking when switching apps or locking the screen; ends if turned off or restricted by the system';

  @override
  String get speechLiveSection => 'Live captions';

  @override
  String get speechLiveName => 'Streaming recognizer';

  @override
  String get speechLiveSystemName => 'System recognizer (Mandarin)';

  @override
  String get speechLiveSystemReadyNote => 'Provided by HarmonyOS, no model to download; calls use it automatically';

  @override
  String get speechLiveSystemBusy => 'In use';

  @override
  String get speechLiveSystemBusyNote => 'Voice input or another recognition is using it; tap Retry when it is done';

  @override
  String speechLiveSystemFailedNote(String reason) {
    return 'System recognition isn\'t available on this phone now: $reason';
  }

  @override
  String get speechLiveSystemFooter =>
      'Live captions and barge-in run locally on HarmonyOS.\n\nText sent to AI still uses the recognizer above (cloud uploads audio).';

  @override
  String speechLiveAbsentNote(String mb) {
    return 'Shows words as you speak and reacts faster when you cut in. About $mb, runs locally on your phone';
  }

  @override
  String speechLiveReadyNote(String mb) {
    return 'Using $mb. Calls use it automatically';
  }

  @override
  String get speechLiveBlocked => 'Off';

  @override
  String get speechLiveBlockedNote =>
      'Live captions crashed on this phone and were turned off (calls still work). Delete and redownload to retry.';

  @override
  String get speechLiveFooter =>
      'Live captions and barge-in run on-device.\n\nText sent to AI still uses the recognizer above (cloud uploads audio).';

  @override
  String get speechLiveDeleteTitle => 'Delete the streaming recognizer?';

  @override
  String get speechLiveDeleteBody => 'Calls will stop showing live captions. You can download it again any time.';

  @override
  String get speechCallStarting => 'Connecting';

  @override
  String get speechCallListening => 'Listening';

  @override
  String get speechCallHearing => 'You\'re speaking';

  @override
  String get speechCallThinking => 'Thinking';

  @override
  String get speechCallSpeaking => 'Speaking. Tap the light to skip';

  @override
  String get speechCallMuted => 'Muted';

  @override
  String get speechCallEnded => 'Call ended';

  @override
  String get speechCallEndPermission => 'No microphone permission';

  @override
  String get speechCallEndMicrophone => 'The microphone is busy or can\'t be opened';

  @override
  String get speechCallEndNoRecognizerSignedIn =>
      'Can\'t recognize call audio: your signed-in account can\'t pay for DeepSeek speech on this connection (older DSH or via DSH Remote).\n\nAdd a DeepSeek API key in Settings, or download the voice model in Settings › Voice.';

  @override
  String get speechCallEndNoRecognizer =>
      'Calls need speech recognition: sign in to DeepSeek, add an API key, or download the voice model.';

  @override
  String get speechCallEndBackground => 'Calls end when the app goes to the background';

  @override
  String get speechCallEndFailed => 'Recording failed; the call has ended';

  @override
  String get speechCallSendFailed => 'That didn\'t go through. Say it again';

  @override
  String get speechCallSkipHint => 'Skip this answer';

  @override
  String get speechCallTranscript => 'Captions';

  @override
  String get speechCallTranscriptHint => 'Everything said on this call';

  @override
  String get speechCallTranscriptEmpty => 'Nothing said yet. What you both say is written down here, line by line.';

  @override
  String get speechCallTranscriptCut => 'You cut in here';

  @override
  String get speechCallMute => 'Mute';

  @override
  String get speechCallUnmute => 'Unmute';

  @override
  String get speechCallHangUp => 'Hang up';

  @override
  String get speechCallSpeakerOn => 'Speaker';

  @override
  String get speechCallEarpiece => 'Earpiece';

  @override
  String get speechBackdropTitle => 'Call background';

  @override
  String get speechCallSettings => 'Call settings';

  @override
  String get speechCallPause => 'Pause before she answers';

  @override
  String get speechCallPauseQuick => 'Short';

  @override
  String get speechCallPauseNormal => 'Medium';

  @override
  String get speechCallPausePatient => 'Long';

  @override
  String get speechCallPauseHint => 'Pick Long if she cuts in while you pause; Short if she feels slow to answer.';

  @override
  String get speechCallSpeechSection => 'Voice and recognition';

  @override
  String get speechCallVoice => 'Her voice';

  @override
  String get speechCallSpeechHint => 'Changes apply from the next sentence.';

  @override
  String get speechBackdropSea => 'Deep sea';

  @override
  String get speechBackdropImage => 'My picture';

  @override
  String get speechBackdropImagePick => 'Pick a picture';

  @override
  String get speechBackdropCompanion => 'Companion';

  @override
  String get speechBackdropHint =>
      'Pictures are softened and darkened so captions stay readable. With your companion, she speaks along with the voice.';

  @override
  String get speechBackdropHintChange =>
      'Tap My picture again to change it. With your companion, she speaks along with the voice.';

  @override
  String get speechBackdropNoCompanion => 'Set her up in the companion room first to bring her into calls.';

  @override
  String get speechBackdropReplace => 'Change picture';

  @override
  String get speechBackdropPickFailed => 'That picture can\'t be used. Try another';

  @override
  String get speechCallVisual => 'Light';

  @override
  String get speechCallVisualRing => 'Ring';

  @override
  String get speechCallVisualMono => 'Line';

  @override
  String get speechCallVisualGlass => 'Orb';

  @override
  String get speechInsecure => 'Service URL isn\'t HTTPS—won\'t send your key.';

  @override
  String starPromptTitle(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: 'I’ve kept you company in DSH Go for $hours hours now~',
      one: 'I’ve kept you company in DSH Go for an hour now~',
      zero: 'I’ve kept you company in DSH Go for half an hour now~',
    );
    return '$_temp0';
  }

  @override
  String get starPromptBody =>
      'DSH Go is free and open source. If it’s made your phone a little nicer to use, please give it a Star — it means so much to this little whale!';

  @override
  String get starPromptPlea => 'Pretty please~ It really matters!!';

  @override
  String get starPromptBody2 =>
      'Looks like you like it here! A Star takes a few seconds, helps more people find DSH Go, and keeps this little whale going!';

  @override
  String get starPromptPlea2 => 'Just one star from you~';

  @override
  String get starPromptBody3 =>
      'DSH Go is free, with no ads — Stars are how more people get to see it. If it’s helped you, would you give this little whale a star?';

  @override
  String get starPromptPlea3 => 'Waiting here with hopeful eyes~';

  @override
  String get starPromptBody4 =>
      'I’ve been here all along. If DSH Go is something you open every day now, a Star is the best thank-you its author could get.';

  @override
  String get starPromptPlea4 => 'Pretty please, just one tap~';

  @override
  String get starPromptBody5 =>
      'This is the last time I’ll ask. Star or not, I’ll keep you company all the same. But if you’d like, a Star would make this little whale very happy!';

  @override
  String get starPromptPlea5 => 'Last time, pretty please!';

  @override
  String get starPromptStar => 'Star it on GitHub';

  @override
  String get starPromptDone => 'Already starred';

  @override
  String get starPromptLater => 'Maybe later';

  @override
  String get starSettingsTitle => 'Star DSH Go on GitHub';

  @override
  String get starMonthTitle => 'DSH Go is one month old⁠~';

  @override
  String get starMonthBody =>
      'In its first month of public beta, DSH Go shipped 20+ releases and loads of new features, and it’s still free and open source. The more Stars, the more people find it — on its one-month birthday, would you give it one?';

  @override
  String get starMonthPlea =>
      'Over 35,000 people have starred it already — yours is the one missing⁠~ Help make AI for everyone!';

  @override
  String get hubStartPage => 'Start page';

  @override
  String get hubChatSuggestions => 'Chat suggestions';

  @override
  String get hubChatSuggestionsHint => 'Show chat suggestions on the start page';

  @override
  String get searchKwChatSuggestions => 'start page,empty page,new chat,chat suggestions,suggestion cards';

  @override
  String get phoneStartupFailureStopping => 'Startup failed; stopping';

  @override
  String phoneStartupFailureStoppingDetail(String reason) {
    return 'Startup failed; stopping. $reason';
  }

  @override
  String get phoneStartupTokenTimeout => 'Startup timed out (no startup token after 180 seconds). Check the logs.';

  @override
  String get phoneStartupPortNotReady =>
      'Startup token received, but the local service port isn\'t ready. Check the logs.';

  @override
  String get stateDiagnosticsSubject => 'DSH Go diagnostics bundle';

  @override
  String get stateStoragePermission => 'No storage permission to save to Downloads';

  @override
  String get stateDiagnosticsStorageFull => 'Not enough storage to create the diagnostics bundle';

  @override
  String get stateDiagnosticsExportFailed => 'Couldn’t export diagnostics bundle';

  @override
  String get stateForumUnreachable => 'Can’t reach the forum';

  @override
  String get stateSignInExpired => 'Sign-in expired. Sign in again.';

  @override
  String get stateForbidden => 'Permission denied';

  @override
  String get stateForumContentMissing => 'Content not found or deleted';

  @override
  String get stateTooManyActions => 'Too many actions. Try again later.';

  @override
  String get stateForumSendFailed => 'Couldn’t send';

  @override
  String get stateForumServerError => 'The forum is having trouble';

  @override
  String get stateBrowserOpenFailed => 'Couldn’t open the browser';

  @override
  String get stateSignInStartFailed => 'Couldn’t start sign-in';

  @override
  String get stateSignInIncompleteRetry => 'Sign-in didn’t finish. Try again.';

  @override
  String get statePluginLabel => 'Plugin';

  @override
  String get stateConfigLabel => 'Configuration';

  @override
  String get stateConfigShare => 'Shared configuration';

  @override
  String get stateShareCode => 'Share code';

  @override
  String get stateCopyShareCodeFirst => 'Copy a share code from Share first';

  @override
  String get stateFileOpenFailed => 'Can’t open this file';

  @override
  String get stateLinkOpenFailed => 'Can’t open this link';

  @override
  String get stateAlertPublicDone => 'A turn finished';

  @override
  String get stateAlertPublicFailed => 'A turn failed';

  @override
  String get stateAlertPublicStopped => 'A turn stopped';

  @override
  String get stateAlertPublicApproval => 'A step needs your approval';

  @override
  String get stateAlertPublicQuestion => 'A question needs your answer';

  @override
  String get stateAlertTurnDone => 'This turn finished';

  @override
  String get stateAlertOutputLimit => 'Ended · Output limit reached';

  @override
  String get stateAlertTurnBlocked => 'This turn was blocked';

  @override
  String get stateAlertEngineRestarted => 'Interrupted · Engine restarted';

  @override
  String get stateAlertMissingKey => 'Error · No API key set';

  @override
  String get stateAlertTurnFailed => 'This turn failed';

  @override
  String get stateRunCommand => 'Run command';

  @override
  String get stateWriteFile => 'Write file';

  @override
  String get stateEditFile => 'Edit file';

  @override
  String get stateOpenPage => 'Open web page';

  @override
  String get stateWebSearch => 'Web search';

  @override
  String get stateAlertQuestion => 'A question for you';

  @override
  String get stateSizeSmall => 'Small';

  @override
  String get stateSizeStandard => 'Standard';

  @override
  String get stateSizeLarge => 'Large';

  @override
  String get stateSizeCustom => 'Custom';

  @override
  String get statePetDone => 'Done';

  @override
  String get statePetFailed => 'Something went wrong';

  @override
  String get statePhoneNotReady => 'Phone control isn’t ready';

  @override
  String get stateBackgroundRestricted => 'Background network access is restricted';

  @override
  String get stateBackgroundFinish => 'Let chats finish in the background';

  @override
  String get stateDeepSeekAccount => 'DeepSeek account';

  @override
  String get stateAccountUnreachable => 'Can’t reach DeepSeek';

  @override
  String get stateAccountUnavailable => 'DeepSeek sign-in is unavailable';

  @override
  String get stateSignInIncomplete => 'Sign-in didn’t finish';

  @override
  String get stateSignInTimeout => 'Sign-in timed out';

  @override
  String get stateSignInSaveFailed => 'Couldn’t save sign-in details';

  @override
  String get stateEngineNotReady => 'The engine isn’t ready';

  @override
  String get stateSignInInterrupted => 'Sign-in interrupted';

  @override
  String get stateAccountUnsupported => 'This engine doesn’t support account sign-in';

  @override
  String get stateCheckPhoneNetwork => 'Check your phone’s network and try again';

  @override
  String get stateServiceUnavailableRetry => 'Service unavailable. Try again later.';

  @override
  String get stateAuthorizationFailed => 'Authorization failed. Sign in again.';

  @override
  String get stateAuthorizationExpired => 'Authorization page expired. Sign in again.';

  @override
  String get stateRestartEngineRetry => 'Restart from Engine, then try again';

  @override
  String get stateEngineStartingRetry => 'The engine is starting. Try again later.';

  @override
  String get stateEngineDisconnectedSignIn => 'Engine disconnected. Sign in again.';

  @override
  String get stateUpdateRuntimeOrKey => 'Update the runtime or use an API key';

  @override
  String get stateEngineDisconnected => 'Engine disconnected';

  @override
  String get stateAgentError => 'Error';

  @override
  String get stateNotRunning => 'Not running';

  @override
  String get stateAgentOneShot => 'One-shot';

  @override
  String get stateAgentContinuable => 'Continuable';

  @override
  String get stateAgentExternal => 'External task';

  @override
  String get stateSubagent => 'Subagent';

  @override
  String get stateParentChat => 'Parent chat';

  @override
  String get statePreparing => 'Provisioning';

  @override
  String get stateIconMist => 'Mist blue';

  @override
  String get stateIconNight => 'Nightfall';

  @override
  String get stateIconFrost => 'Frost white';

  @override
  String get stateIconInk => 'Ink';

  @override
  String get stateAppDisclaimer => 'Built on DeepSeek Harness · Unofficial DeepSeek app';

  @override
  String get stateWallpaper => 'Wallpaper';

  @override
  String get stateFileMissing => 'File not found. It may have been deleted or moved.';

  @override
  String get stateFileNoApp => 'No app on this phone can open this file type';

  @override
  String get stateFileConnectionLimit => 'File is too large for this connection';

  @override
  String get stateFileReadUnsupported => 'This connection can’t read files';

  @override
  String get stateArtifactImage => 'Image';

  @override
  String get stateArtifactDocument => 'Document';

  @override
  String get stateArtifactSheet => 'Spreadsheet';

  @override
  String get stateArtifactSlides => 'Presentation';

  @override
  String get stateArtifactArchive => 'Archive';

  @override
  String get stateArtifactAudio => 'Audio';

  @override
  String get stateArtifactVideo => 'Video';

  @override
  String get stateArtifactWeb => 'Web page';

  @override
  String get stateArtifactText => 'Text';

  @override
  String get stateArtifactFile => 'File';

  @override
  String get statePrivateKeyTooLarge => 'File is too large to be a private key';

  @override
  String get stateBotTeamBusy => 'Another DSH is using this team';

  @override
  String get stateBotOperationFailed => 'Couldn’t finish. Try again.';

  @override
  String get stateBotMissing => 'This host doesn’t have DS Bot';

  @override
  String get stateHostAuthFailed => 'Host authentication failed';

  @override
  String get stateUnexpectedError => 'Something went wrong';

  @override
  String get stateGroupChat => 'Group chat';

  @override
  String get stateBotNewMessage => 'New bot message';

  @override
  String get stateChatAgentBusy => 'AI is busy. Try again later.';

  @override
  String get stateChatWriterHeld => 'This chat is in use elsewhere';

  @override
  String get stateChatModelUnavailable => 'This model is unavailable';

  @override
  String get stateChatAttachmentInvalid => 'Can’t send this attachment';

  @override
  String get stateChatForkUnavailable => 'Can’t branch here';

  @override
  String get stateChatPresetBroken => 'A plugin in this preset didn’t load';

  @override
  String get stateChatPresetMissing => 'This preset can’t be found';

  @override
  String stateChatPresetGone(String preset) {
    return 'Preset “$preset” isn’t available. The plugin that provides it may have been removed or may not work with this engine version';
  }

  @override
  String get stateChatImagesTooLarge => 'Images are too large. Send fewer at once.';

  @override
  String get stateChatSyncInterrupted => 'Chat sync interrupted';

  @override
  String get stateChatSynchronizing => 'Syncing chat';

  @override
  String get stateChatSyncRetry => 'Sync again';

  @override
  String get stateChatSyncRequired => 'Chat is not synced yet. Sync again and retry.';

  @override
  String get stateChatAutoApproveFailed => 'Couldn’t allow automatically';

  @override
  String get stateCommandMissing => 'Command not found';

  @override
  String get stateCommandFailed => 'Command didn’t run';

  @override
  String get stateChatStopSteered => 'Couldn’t stop this turn. Sent as a steer.';

  @override
  String get stateChatTextOnlyModel =>
      'Sent as files (model doesn’t declare vision). Switch models or set its Input to “Text + image”.';

  @override
  String get stateAttachmentUploadFailed => 'Couldn’t upload attachment';

  @override
  String get stateChatImageModelRequired =>
      'Model doesn’t declare vision. Switch models or set its Input to “Text + image” to send.';

  @override
  String get stateSendFailed => 'Couldn’t send';

  @override
  String get stateChatStopFailed => 'Couldn’t stop. Try again.';

  @override
  String get stateChatTurnEnded => 'This turn has ended. Your message will start a new turn.';

  @override
  String get stateChatSteerFailed => 'Couldn’t steer';

  @override
  String get stateChatUndoTooLate => 'Too late. AI has already read this message.';

  @override
  String get stateChatUndoFailed => 'Couldn’t undo';

  @override
  String get stateChatApprovalFailed => 'Couldn’t submit approval';

  @override
  String get stateChatAnswerFailed => 'Couldn’t submit answer';

  @override
  String get stateChatModelSwitchFailed => 'Couldn’t switch model';

  @override
  String get stateChatHistoryFailed => 'Couldn’t load history';

  @override
  String get stateChatBranchLastReply => 'Branch only from the last reply of a finished turn';

  @override
  String get stateChatBranchFailed => 'Couldn’t branch';

  @override
  String get stateChatEarlierHistoryFailed => 'Couldn’t load earlier history';

  @override
  String get stateChatNoEarlierHistory => 'This action needs earlier chat history, but none is available.';

  @override
  String get stateCommandNewDescription => 'Start a new chat';

  @override
  String get stateModelLabel => 'Model';

  @override
  String get stateCommandModelDescription => 'Change model and thinking depth';

  @override
  String get stateCommandExportLabel => 'Export logs';

  @override
  String get stateCommandExportDescription => 'Export this chat’s full history as a ZIP to share or save to Downloads';

  @override
  String get stateAllFeatures => 'All features';

  @override
  String get stateCommandFeaturesDescription => 'Access every feature in DSH Web';

  @override
  String get stateCompactLabel => 'Compact';

  @override
  String get stateCommandCompactDescription => 'Compact the chat above to free up context';

  @override
  String get statePermissionLabel => 'Permission';

  @override
  String get stateCommandPermissionDescription => 'Switch the permission preset (sandbox mode + approval policy)';

  @override
  String get stateCommandPermissionHint => '<preset name>';

  @override
  String get statePlanLabel => 'Plan';

  @override
  String get stateCommandPlanDescription => 'Enter or leave Plan mode';

  @override
  String get stateGoalLabel => 'Goal';

  @override
  String get stateCommandGoalDescription => 'Set or view the goal for a long-running task';

  @override
  String get stateFeedbackLabel => 'Feedback';

  @override
  String get stateCommandFeedbackDescription => 'Send feedback on this chat';

  @override
  String get stateCommandFeedbackHint => '<message>';

  @override
  String get stateShareFileTooLarge => 'A file was too large and wasn’t added';

  @override
  String get stateShareFileUnreadable => 'Couldn’t read a file';

  @override
  String get stateShareImagesOnly => 'This host can only send images';

  @override
  String get stateComposerInserted => 'Added to the composer';

  @override
  String get stateCordisPending => 'Pending';

  @override
  String get stateCordisStarting => 'Starting';

  @override
  String get stateCordisRunFailed => 'Run failed';

  @override
  String get stateCordisNoApproval => 'Run permission wasn’t granted';

  @override
  String get stateCordisBackendFailed => 'Couldn’t start the background component';

  @override
  String get stateCordisClientLoadFailed => 'Couldn’t load the interface';

  @override
  String get stateCordisRenderFailed => 'Couldn’t display the interface';

  @override
  String get stateCordisFailed => 'Couldn’t run';

  @override
  String get stateDrawerAll => 'All';

  @override
  String get stateDrawerUnread => 'Unread';

  @override
  String get stateDrawerToday => 'Today';

  @override
  String get stateDrawerThisWeek => 'This week';

  @override
  String get stateDrawerEarlier => 'Earlier';

  @override
  String get stateEngineAuthFailed => 'Engine authentication failed';

  @override
  String get stateChatMissing => 'This chat is gone';

  @override
  String get stateChatFormatUnsupported =>
      'This engine can’t read this chat’s log format. Export diagnostics to check.';

  @override
  String get stateEngineUnsupported => 'Not supported by this engine version';

  @override
  String get stateEngineServiceUnavailable => 'Engine service isn’t ready. Check logs or export diagnostics.';

  @override
  String get stateEngineOperationUnavailable => 'Engine can’t run this right now. Check the engine logs.';

  @override
  String get stateSettingsRefreshed => 'Changed elsewhere. Refreshed.';

  @override
  String get stateCredentialFromEnvironment => 'Provided by the engine’s environment; can’t edit here';

  @override
  String get stateSettingsFromFile => 'Set by configuration file';

  @override
  String get stateSettingsInteger => 'Enter a whole number';

  @override
  String get stateSettingsInvalidFormat => 'Invalid format';

  @override
  String get stateSettingsReadOnly => 'Engine settings are read-only';

  @override
  String get statePluginDisabled => 'Plugin is disabled';

  @override
  String get stateSettingsRestartRequired => 'Restart the engine to change this';

  @override
  String get stateSettingsInvalidValue => 'Invalid value';

  @override
  String get stateSettingsRejected => 'The engine didn’t accept this value';

  @override
  String get stateInventoryEnabled => 'Enabled';

  @override
  String get stateInventoryDisabled => 'Disabled';

  @override
  String get stateLoading => 'Loading';

  @override
  String get stateInventoryWaiting => 'Waiting for dependencies';

  @override
  String get stateInventoryConditional => 'Conditional';

  @override
  String get stateBundleBuiltIn => 'Built into DSH';

  @override
  String get stateBundleHeadless => 'Headless';

  @override
  String get stateConfigFile => 'Configuration file';

  @override
  String get stateGoalEmpty => 'Goal can’t be empty';

  @override
  String get stateGoalPauseFailed => 'Couldn’t pause';

  @override
  String get stateGoalResumeFailed => 'Couldn’t resume';

  @override
  String get stateGoalClearOffline => 'Couldn’t clear: Can’t reach the engine';

  @override
  String get stateGoalClearFailed => 'Couldn’t clear';

  @override
  String get stateGoalStale => 'Goal changed. Try again.';

  @override
  String get stateGoalMissing => 'Goal is gone';

  @override
  String get stateGoalChatNotReady => 'Chat isn’t ready. Try again later.';

  @override
  String get stateGoalTurnsExhausted => 'No turns left';

  @override
  String get stateGoalStateChanged => 'Goal status changed';

  @override
  String get stateSshHost => 'SSH host';

  @override
  String get stateHostBrowserFailed => 'Couldn’t open browser. Copy the sign-in link and open it manually.';

  @override
  String get stateSignInFailed => 'Couldn’t sign in';

  @override
  String get stateMarketTooLarge => 'Plugin catalog is too large. Download stopped.';

  @override
  String get stateMarketUnreachable => 'Can’t reach the plugin catalog';

  @override
  String get stateMarketInsecure => 'Couldn’t connect securely to the plugin catalog';

  @override
  String get stateMarketTimeout => 'Plugin catalog timed out';

  @override
  String get stateMarketInterrupted => 'Plugin catalog download interrupted';

  @override
  String get stateRegistryDefault => 'Default registry';

  @override
  String get stateRegistryNpm => 'Official npm registry';

  @override
  String get stateRegistryMirror => 'npmmirror mirror';

  @override
  String get statePluginIncompatible => 'This plugin doesn’t support the current DSH version.';

  @override
  String get statePluginInstallCancelled => 'Installation cancelled';

  @override
  String get statePluginNoChanges => 'Nothing was changed';

  @override
  String get statePluginIncompatibleTitle => 'Incompatible with this DSH';

  @override
  String get statePluginNetworkFailed => 'Can’t connect';

  @override
  String get statePluginSourceUnreachable => 'Can’t reach the plugin’s source website';

  @override
  String get statePluginDownloadTimeout => 'Download timed out';

  @override
  String get statePluginRegistryUnavailable => 'Registry isn’t responding';

  @override
  String get statePluginPnpmMissing => 'pnpm missing';

  @override
  String get statePluginPhonePnpmMissing => 'pnpm is missing on this phone';

  @override
  String get statePluginHostPnpmMissing => 'pnpm is missing on this host';

  @override
  String get statePluginNotFound => 'Plugin not found';

  @override
  String get statePluginPackageMissing => 'Package not found in the registry';

  @override
  String get statePluginTooNew => 'Version is too new';

  @override
  String get statePluginWaitForRelease => 'Available to install 24 hours after release';

  @override
  String get statePluginVersionMissing => 'Version not found';

  @override
  String get statePluginRegistryVersionMissing => 'This version isn’t in the registry yet';

  @override
  String get stateDeviceStorageFull => 'Not enough device storage';

  @override
  String get statePluginNoWritePermission => 'No write permission';

  @override
  String get statePluginConfigReadOnly => 'Engine configuration directory isn’t writable';

  @override
  String get statePluginIntegrityFailed => 'File verification failed';

  @override
  String get statePluginDownloadIncomplete => 'Downloaded file is incomplete';

  @override
  String get statePluginBuildScripts => 'Build scripts required';

  @override
  String get statePluginBuildApproval => 'Build scripts need approval';

  @override
  String get statePluginAlreadyInstalled => 'Already installed';

  @override
  String get statePluginUninstallFirst => 'Uninstall before switching versions';

  @override
  String get statePluginInvalid => 'Not a DSH plugin';

  @override
  String get statePluginNoEntry => 'This package has no plugin entry. Installation rolled back.';

  @override
  String get statePluginInUse => 'Plugin is in use';

  @override
  String get statePluginHasDependents => 'Other plugins depend on it';

  @override
  String get statePluginManagedElsewhere => 'Can’t change this here';

  @override
  String get statePluginEngineManaged => 'This plugin is managed by the engine';

  @override
  String get statePluginAuthorizationExpired => 'Authorization expired';

  @override
  String get statePluginBuildChanged => 'Build scripts changed. Reinstall the plugin.';

  @override
  String get statePluginInvalidAddress => 'Invalid installation URL';

  @override
  String get statePluginCatalogInvalidAddress => 'The catalog’s installation URL is invalid';

  @override
  String get statePluginOperationIncomplete => 'Operation didn’t finish';

  @override
  String get statePluginRemoteForbidden => 'This host doesn’t allow remote installation';

  @override
  String get statePluginRelayToggleOnly => 'Relay connections can only turn plugins on or off';

  @override
  String get statePluginManagementUnsupported => 'Host doesn’t support plugin management';

  @override
  String get statePluginEngineUnsupported => 'This engine doesn’t support plugin management';

  @override
  String get statePluginResultMissing => 'Couldn’t get the installation result';

  @override
  String get statePluginResultPending => 'Installation result pending';

  @override
  String get statePluginDisconnected => 'Disconnected';

  @override
  String get statePluginQueued => 'Queued';

  @override
  String get statePluginRemoving => 'Uninstalling old version';

  @override
  String get statePluginInstalling => 'Downloading and installing';

  @override
  String get statePluginApplying => 'Enabling';

  @override
  String get statePluginCancelling => 'Cancelling';

  @override
  String get statePluginInstalledRestart => 'Installed. Restart to apply.';

  @override
  String get statePluginInstallFailed => 'Couldn’t install';

  @override
  String get statePluginConnectFirst => 'Connect to install plugins';

  @override
  String get stateProviderOpenAi => 'OpenAI compatible';

  @override
  String get stateProviderAnthropic => 'Anthropic compatible';

  @override
  String get stateProviderUrlRequired => 'Enter a Base URL';

  @override
  String get stateProviderUrlInvalid => 'Enter a full URL starting with http:// or https://';

  @override
  String get stateProviderUrlSuffix => 'Remove the part after ? or #';

  @override
  String get stateProviderKeyRequired => 'Enter an API key';

  @override
  String get stateProviderKeyOnly => 'Paste only the key, without the variable name';

  @override
  String get stateProviderKeyQuotes => 'Remove the surrounding quotes';

  @override
  String get stateProviderKeyInvalid => 'Key contains invalid characters';

  @override
  String get stateProviderModelRequired => 'Enter a model ID';

  @override
  String get stateProviderModelSpaces => 'Model ID can’t contain spaces';

  @override
  String get stateProviderAlreadyAdded => 'Already added';

  @override
  String get stateProviderConflict => 'Provider changed. Go back and try again.';

  @override
  String get stateProviderUnsupported => 'This engine version doesn’t support this action';

  @override
  String get stateProviderKeyRejected => 'API key is invalid or lacks permission';

  @override
  String get stateProviderModelsMissing =>
      'Model list not found. Check the Base URL, or add models manually if unsupported.';

  @override
  String get stateProviderRateLimited => 'Too many requests. Try again later.';

  @override
  String get stateProviderResponseTooLarge => 'Response is too large';

  @override
  String get stateProviderUnreachable => 'Can’t reach this address. Check the Base URL and network.';

  @override
  String get stateProviderModelsUnreadable => 'Couldn’t read the model list. Check the Base URL.';

  @override
  String get stateProviderManualModels => 'This protocol can’t list models. Add them manually.';

  @override
  String get stateProviderConfigRejected => 'The engine rejected this configuration. Check the protocol and model.';

  @override
  String get stateProviderOffline => 'Can’t reach the engine';

  @override
  String get stateSafeStartupFailed => 'Failed to start';

  @override
  String get stateSafeCrashedEarly => 'Crashed shortly after starting';

  @override
  String get stateSafeCrashedLate => 'Crashed while running';

  @override
  String get stateSafeKilled => 'Stopped by the system';

  @override
  String get stateSafeManualEntry => 'I entered Safe mode manually';

  @override
  String get stateScheduleNotCreated => 'Chat ended without creating the automation';

  @override
  String get stateScheduleChatFailed => 'Chat failed';

  @override
  String get stateScheduleResultPending => 'Still waiting for a result';

  @override
  String get statePlanPending => 'Plan review';

  @override
  String get stateQuestionPending => 'Needs an answer';

  @override
  String get stateExportRelayUnsupported => 'Export isn’t available over Relay yet';

  @override
  String get stateExportChatMissing => 'Chat not found';

  @override
  String get stateExportFailed => 'Couldn’t export';

  @override
  String get stateSizeExtraLarge => 'Extra large';

  @override
  String get stateSubscriptionUnsupported => 'This engine doesn’t support subscription sign-in';

  @override
  String get stateSubscriptionUnreachable => 'Can’t reach the sign-in service. Check your network and try again.';

  @override
  String get stateSubscriptionSignInFailed => 'Couldn’t finish signing in. Try again.';

  @override
  String get stateSubscriptionTimeout => 'Request timed out. Check your network and try again.';

  @override
  String get stateSubscriptionDisconnected => 'Engine disconnected. Try again later.';

  @override
  String get stateTerminalLimit => 'Terminal limit reached';

  @override
  String get stateTerminalStartFailed => 'Couldn’t start terminal';

  @override
  String get stateTerminalDisabledOnHost =>
      'Remote terminal is off on this computer. Enable “Terminal” in its Remote settings and retry.';

  @override
  String get stateTileDuotone => 'Duotone';

  @override
  String get stateTileGeometric => 'Geometric';

  @override
  String get stateTileGlassy => 'Glass';

  @override
  String get stateUiNative => 'Native';

  @override
  String get stateDefaultWorkspace => 'Default workspace';

  @override
  String stateDiagnosticsSaved(String where) {
    return 'Saved to $where';
  }

  @override
  String get stateDownloadsPrefix => 'Downloads/';

  @override
  String stateSharePluginCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count plugins', one: '1 plugin');
    return '$_temp0';
  }

  @override
  String stateShareSkillCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count skills', one: '1 skill');
    return '$_temp0';
  }

  @override
  String stateShareSettingCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count settings groups',
      one: '1 settings group',
    );
    return '$_temp0';
  }

  @override
  String stateAlertCompletedReply(String reply) {
    return 'Completed · $reply';
  }

  @override
  String stateAlertErrorDetail(String detail) {
    return 'Error · $detail';
  }

  @override
  String stateAlertUseTool(String name) {
    return 'Use tool $name';
  }

  @override
  String stateAlertApprovalAction(String action) {
    return 'Needs approval: $action';
  }

  @override
  String stateAlertApprovalReason(String action, String reason) {
    return 'Needs approval: $action · $reason';
  }

  @override
  String stateAlertQuestions(String question, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Question for you: $question ($count total)',
      one: 'Question for you: $question (1 total)',
    );
    return '$_temp0';
  }

  @override
  String stateAlertQuestionText(String question) {
    return 'Question for you: $question';
  }

  @override
  String statePetChatsDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count chats finished',
      one: '1 chat finished',
    );
    return '$_temp0';
  }

  @override
  String statePetChatsFailed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count chats failed',
      one: '1 chat failed',
    );
    return '$_temp0';
  }

  @override
  String statePetChatsApproval(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count chats need approval',
      one: '1 chat needs approval',
    );
    return '$_temp0';
  }

  @override
  String statePetChatsQuestion(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count chats need your answer',
      one: '1 chat needs your answer',
    );
    return '$_temp0';
  }

  @override
  String stateAttachmentEmpty(String name) {
    return '“$name” is empty';
  }

  @override
  String stateAttachmentImageLimit(String name) {
    return 'Image “$name” exceeds 20 MB';
  }

  @override
  String stateAttachmentFileLimit(String name) {
    return 'File “$name” exceeds 200 MB';
  }

  @override
  String get stateAttachmentTotalLimit => 'Attachments exceed 400 MB in total';

  @override
  String stateBotFinished(String name) {
    return '$name finished working';
  }

  @override
  String stateBotQuestion(String name, String text) {
    return '$name asks: $text';
  }

  @override
  String stateBotApproval(String name, String text) {
    return '$name needs approval: $text';
  }

  @override
  String get stateCommandPlanHint => '[off | request]';

  @override
  String get stateCommandGoalHint => '[goal | clear | pause | resume]';

  @override
  String stateShareReadFailed(String name) {
    return 'Couldn’t read “$name”';
  }

  @override
  String stateShareAttachmentLimit(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Up to $count attachments per message',
      one: 'Up to 1 attachment per message',
    );
    return '$_temp0';
  }

  @override
  String stateShareNamedFileTooLarge(String name) {
    return '“$name” is too large and wasn’t added';
  }

  @override
  String stateShareTextTruncated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Text is too long. Kept the first $count characters.',
      one: 'Text is too long. Kept the first character.',
    );
    return '$_temp0';
  }

  @override
  String stateSettingsMinimum(String bound) {
    return 'Must be at least $bound';
  }

  @override
  String stateSettingsMaximum(String bound) {
    return 'Must be at most $bound';
  }

  @override
  String stateSettingsMultiple(String bound) {
    return 'Must be a multiple of $bound';
  }

  @override
  String stateSettingsMinLength(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'At least $count characters',
      one: 'At least 1 character',
    );
    return '$_temp0';
  }

  @override
  String stateSettingsMaxLength(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'At most $count characters',
      one: 'At most 1 character',
    );
    return '$_temp0';
  }

  @override
  String stateEngineHttpRejected(int status) {
    return 'The engine rejected the request ($status)';
  }

  @override
  String stateGoalActionOffline(String action) {
    return '$action: Can’t reach the engine';
  }

  @override
  String stateHostRemoteLabel(String name) {
    return '$name · Remote';
  }

  @override
  String stateMarketHttpError(int status) {
    return 'Can’t open the plugin catalog (HTTP $status)';
  }

  @override
  String statePluginRuntimeIncompatible(String version) {
    return 'This plugin doesn’t support the current DSH version ($version).';
  }

  @override
  String statePluginRequiredVersion(String wanted, String current) {
    return 'This plugin requires DSH $wanted. Current version: $current.';
  }

  @override
  String get statePluginRegistryUnreachable => 'Can’t reach the registry';

  @override
  String statePluginNamedRegistryUnreachable(String registry) {
    return 'Can’t reach the registry ($registry)';
  }

  @override
  String statePluginBuildsPending(String builds) {
    return 'Needs approval: $builds';
  }

  @override
  String statePluginRegistryProgress(String registry, int attempt, int attempts) {
    return 'Downloading from $registry (registry $attempt/$attempts)';
  }

  @override
  String stateProviderServiceUnavailable(int status) {
    return 'Service unavailable ($status)';
  }

  @override
  String stateProviderServiceStatus(int status) {
    return 'Service returned $status';
  }

  @override
  String stateProviderKeySaveFailed(String reason) {
    return 'Provider saved, but the key wasn’t: $reason';
  }

  @override
  String stateSafeSuspectPlugins(String what, String plugins) {
    return '$what, suspected plugins: $plugins';
  }

  @override
  String stateSafePreflightFailed(String what, String checks) {
    return '$what, startup checks failed: $checks';
  }

  @override
  String get stateListSeparator => ', ';

  @override
  String stateSafeRepairPrompt(String what) {
    return 'My DSH has a problem in normal mode ($what). Follow the Safe mode instructions to find the cause. Fix the web configuration using reversible changes, verify startup with dsh-app-plugins trial, then tell me what changed.';
  }

  @override
  String stateScheduleCreatePrompt(String title, String rule, String args) {
    return 'Create automation “$title”: $rule.\nCall schedule_create exactly once, using these arguments unchanged. Don’t run the task now.\n\n```json\n$args\n```';
  }

  @override
  String stateActionReason(String action, String reason) {
    return '$action: $reason';
  }

  @override
  String stateAlertPreviewRun(String value) {
    return 'Run: $value';
  }

  @override
  String stateAlertPreviewWrite(String value) {
    return 'Write: $value';
  }

  @override
  String stateAlertPreviewEdit(String value) {
    return 'Edit: $value';
  }

  @override
  String stateAlertPreviewOpen(String value) {
    return 'Open: $value';
  }

  @override
  String stateAlertPreviewUse(String value) {
    return 'Use tool: $value';
  }

  @override
  String get stateUiWeb => 'Web';

  @override
  String statePluginRegistryProgressUnknown(String registry, int attempt) {
    return 'Downloading from $registry (registry $attempt)';
  }

  @override
  String get stateProviderTokenCountInvalid => 'Enter a number, like 128K';

  @override
  String get appSlogan => 'Anytime, anywhere. Just Go!';

  @override
  String get statePasteEmpty => 'No text on the clipboard to paste';

  @override
  String get statePasteDenied => 'Paste wasn’t allowed. Tap Paste again.';

  @override
  String get statePasteBusy => 'The paste prompt is still closing. Finish or cancel it, then retry.';

  @override
  String get statePasteFailed => 'Couldn’t read clipboard. Retry or type it in.';

  @override
  String get systemActionsTitle => 'System actions';

  @override
  String get systemActionsSubtitle => 'Let the AI open apps and system pages for you. Turn it off anytime';

  @override
  String get systemActionsReady => 'On';

  @override
  String get systemActionsWaitingEngine => 'On, waiting for the local engine';

  @override
  String get systemActionsOffScreen => 'On, works once you\'re back in DSH Go';

  @override
  String get systemActionsConnecting => 'Connecting';

  @override
  String get systemActionsUnavailable => 'On, can\'t connect right now, retrying';

  @override
  String get systemActionsUnsupported => 'Not available in this version';

  @override
  String get systemActionsToggleFailed => 'Couldn\'t save. Try again';

  @override
  String get systemActionsRemoteTitle => 'You\'re connected to a remote host';

  @override
  String get systemActionsRemoteHint => 'System actions only work in the local engine\'s chats';

  @override
  String get systemActionsOnScreenTitle => 'Only works with DSH Go on screen';

  @override
  String get systemActionsOnScreenBody =>
      'The system blocks background apps from running these. After opening another app, the AI pauses until you return to DSH Go.';

  @override
  String get systemActionsCanTitle => 'What it can do';

  @override
  String get systemActionsCanOpen => 'Open an app or link';

  @override
  String get systemActionsCanOpenHint => 'Apps by package name, not by display name';

  @override
  String get systemActionsCanPages => 'Calendar, dialer, share, navigation';

  @override
  String get systemActionsCanPagesHint => 'Opens the system page; the last step is yours';

  @override
  String get systemActionsCanSettings => 'Some system settings pages';

  @override
  String get systemActionsCanSettingsHint => 'Mobile network, display, sound, NFC and this app\'s notifications';

  @override
  String get systemActionsCanNotify => 'Send a notification';

  @override
  String get systemActionsCanNotifyHint => 'Sending it doesn\'t mean you\'ve seen it';

  @override
  String get systemActionsCanClipboard => 'Write the clipboard';

  @override
  String get systemActionsCanClipboardHint => 'Write only, never read';

  @override
  String get systemActionsCanHandoff => 'Hand back to you';

  @override
  String get systemActionsCanHandoffHint => 'You handle sign-in or codes, then tap “Continue”';

  @override
  String get systemActionsCannotTitle => 'What it can\'t do';

  @override
  String get systemActionsCannotScreen => 'See the screen or tap inside other apps';

  @override
  String get systemActionsCannotScreenHint => 'The system doesn\'t allow it';

  @override
  String get systemActionsCannotOther => 'Read the clipboard, find apps by name, SMS';

  @override
  String get systemActionsCannotOtherHint => 'No reliable system API; the AI will report it as unsupported';

  @override
  String get systemActionsConfirmTitle => 'Confirmation';

  @override
  String get systemActionsConfirmValue => 'Follows permissions';

  @override
  String get systemActionsConfirmHint =>
      'Follows chat permissions: asks each time by default, skipped under Full access';

  @override
  String get systemActionsPermissionNote =>
      'System actions use these permissions too: skipped under Full access, otherwise asks each time.';

  @override
  String get systemActionsLogHint => 'Records what ran and how it ended, not the content';

  @override
  String get systemActionsLogEmptyHint => 'System actions the AI uses are listed here';

  @override
  String get systemActionsOpenedUi => 'Page opened';

  @override
  String get systemActionsResultUnknown => 'Outcome unknown';

  @override
  String get systemActionsNotSupported => 'Not supported';

  @override
  String get systemActionsNotRun => 'Didn\'t run';

  @override
  String get systemActionsDisclosureTitle => 'Before turning on system actions';

  @override
  String get systemActionsDisclosureIntro =>
      'Once on, the AI can open apps and system pages from chat. Here’s what to know:';

  @override
  String get systemActionsDisclosureWhatTitle => 'What it does';

  @override
  String get systemActionsDisclosureWhatBody =>
      'Opens apps, links, and calendar, dialer, share, or navigation pages; sends notifications, writes the clipboard, and hands steps back to you.\n\nIf system reminders are enabled in this version, it can also set alarms and timers.';

  @override
  String get systemActionsDisclosureWhenTitle => 'When';

  @override
  String get systemActionsDisclosureWhenBody =>
      'Only when needed in chat while DSH Go is on screen. Asks each time by default, except in Full access chats.';

  @override
  String get systemActionsDisclosureWhoTitle => 'Who gets what';

  @override
  String get systemActionsDisclosureWhoBody => 'Action outcomes return to the chat and go to your selected model.';

  @override
  String get systemActionsDisclosureNeverTitle => 'What it never does';

  @override
  String get systemActionsDisclosureNeverBody =>
      'Never reads your screen or clipboard, or taps other apps. You always confirm the final step for calls, shares, and calendar events.';

  @override
  String get systemActionsDisclosureStopTitle => 'How to stop';

  @override
  String get systemActionsDisclosureStopBody => 'Turn it off here anytime, or tap “Stop” on any hand-back prompt.';

  @override
  String get systemActionsHandoffTitle => 'Your turn';

  @override
  String get systemActionsHandoffNote =>
      'Return to DSH Go and tap “Continue” when done. This only confirms you’re ready—the AI can’t see what happened in other apps.';

  @override
  String get systemActionsHandoffFailed => 'That didn’t go through. Tap again if the prompt is still visible.';

  @override
  String get systemActionsResultOpened => 'Page opened; couldn’t verify whether the action was completed there.';

  @override
  String get systemActionsResultContinued =>
      'You tapped “Continue”—this only records your confirmation, not completion in another app.';

  @override
  String get systemActionsResultNotified => 'The notification was sent. Whether you saw it isn\'t known.';

  @override
  String get systemActionsResultReminder =>
      'Handed to system reminders—the system will trigger it without starting the engine.';

  @override
  String get systemActionsResultClipboard => 'The text is on the clipboard.';

  @override
  String get systemActionsResultUnknownDetail =>
      'The system call may have run with an unknown result. It won’t auto-retry—please check the actual state.';

  @override
  String get systemActionsResultUnsupported => 'HarmonyOS doesn\'t support this action. Nothing ran.';

  @override
  String get systemActionsResultOffScreen => 'DSH Go wasn\'t on screen. Nothing ran.';

  @override
  String get systemActionsResultUnavailable =>
      'System actions are off or unreachable, so nothing ran. Check Settings → System actions.';

  @override
  String get systemActionsResultStopped => 'Stopped.';

  @override
  String get systemActionsResultTimeout => 'Timed out with no outcome.';

  @override
  String get systemActionsResultNotRun => 'Nothing ran.';

  @override
  String get catalogSystemActions => 'System actions';

  @override
  String get catalogSystemActionsSummary => 'Open apps and system pages';

  @override
  String get searchKwSystemActions =>
      'phone control,control phone,open app,open link,calendar,dialer,share,navigation,notification,clipboard,hand back,alarm,timer';

  @override
  String get tavernTitle => 'Tavern';

  @override
  String get tavernImport => 'Import';

  @override
  String get tavernEmptyTitle => 'No characters yet';

  @override
  String get tavernEmptyMessage => 'Import a character card or bring over a chat from DeepSeek';

  @override
  String get tavernContinue => 'Continue';

  @override
  String get tavernCharacters => 'Characters';

  @override
  String tavernImported(String name) {
    return 'Imported “$name”';
  }

  @override
  String get tavernImportLorebook => 'This is a lorebook, not a character card';

  @override
  String get tavernImportFailed => 'Couldn\'t read this card';

  @override
  String get tavernCharacterGone => 'This character is gone';

  @override
  String get tavernDeleteCharacter => 'Delete character';

  @override
  String tavernDeleteCharacterTitle(String name) {
    return 'Delete “$name”?';
  }

  @override
  String get tavernDeleteCharacterMessage => 'Its chats are deleted too.';

  @override
  String get tavernGreeting => 'Greeting';

  @override
  String tavernGreetingOf(int index, int count) {
    return 'Greeting $index/$count';
  }

  @override
  String get tavernStart => 'Start';

  @override
  String get tavernContinueLast => 'Continue where you left off';

  @override
  String get tavernStartNew => 'New chat from this greeting';

  @override
  String get tavernChats => 'Chats';

  @override
  String tavernMessageCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count messages', one: '1 message');
    return '$_temp0';
  }

  @override
  String get tavernCreatorNotes => 'Creator\'s notes';

  @override
  String get tavernDefinition => 'Definition';

  @override
  String tavernComposerHint(String name) {
    return 'Say something to $name…';
  }

  @override
  String get tavernReplying => 'Replying…';

  @override
  String get tavernReady => 'Ready';

  @override
  String get tavernPreviewStatus => 'Preview · sample replies';

  @override
  String get tavernRegenerate => 'Regenerate';

  @override
  String get tavernContinueReply => 'Continue writing';

  @override
  String get tavernDeleteFrom => 'Delete this and everything after';

  @override
  String get tavernPrevious => 'Previous reply';

  @override
  String get tavernNext => 'Next reply';

  @override
  String get tavernErrorNoKey =>
      'Set up a model in Tavern settings first: a DeepSeek API key, or a channel of your own';

  @override
  String get tavernKeyMissing => 'No model yet: add a DeepSeek key, or a channel';

  @override
  String get tavernKeyMissingAction => 'Set up';

  @override
  String get tavernErrorBadKey => 'The API key was refused; check it in Settings';

  @override
  String get tavernErrorBusy => 'The model is busy; try again in a moment';

  @override
  String get tavernErrorNetwork => 'Can\'t connect; check the network and retry';

  @override
  String get tavernErrorTooLong => 'The chat is longer than the model\'s context';

  @override
  String get tavernCutShort => 'Hit the reply limit. Tap Continue, or raise the limit in this chat’s preset.';

  @override
  String get tavernFiltered => 'The content filter stopped part of this reply.';

  @override
  String get tavernErrorBalance => 'Your DeepSeek balance is too low. Top up, then try again';

  @override
  String get tavernErrorParameters => 'The model didn\'t accept this request\'s parameters';

  @override
  String tavernErrorParametersDetail(String detail) {
    return 'The model didn\'t accept this request\'s parameters: $detail';
  }

  @override
  String tavernErrorDetail(String detail) {
    return 'Something went wrong: $detail';
  }

  @override
  String get tavernSettings => 'Tavern settings';

  @override
  String get tavernSettingsModel => 'Model';

  @override
  String get tavernModelFlash => 'Flash';

  @override
  String get tavernModelPro => 'V4 Pro';

  @override
  String get tavernThinking => 'Thinking';

  @override
  String get tavernThinkingSubtitle => 'Think before replying';

  @override
  String get tavernApiKey => 'DeepSeek API key';

  @override
  String get tavernApiKeySet => 'Set';

  @override
  String get tavernApiKeyMissing => 'Not set';

  @override
  String get tavernDeleteChat => 'Delete chat';

  @override
  String get tavernDeleteChatTitle => 'Delete this chat?';

  @override
  String get tavernDeleteChatMessage => 'It can\'t be brought back.';

  @override
  String tavernDeleteFromTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Delete these $count messages?',
      one: 'Delete this message?',
    );
    return '$_temp0';
  }

  @override
  String get tavernDeleteFromMessage =>
      'Deletes this message through the latest, including alternatives and branches. Can’t be undone.';

  @override
  String get tavernSwitchedBranch => 'Switched to another branch';

  @override
  String get tavernUndo => 'Undo';

  @override
  String get tavernSettingsDisplay => 'Display';

  @override
  String get tavernPresets => 'Presets';

  @override
  String get tavernPresetImport => 'Import preset';

  @override
  String get tavernPresetStDefault => 'SillyTavern default';

  @override
  String get tavernPresetStDefaultNote => 'Used when no preset is chosen';

  @override
  String get tavernPresetDefault => 'Default';

  @override
  String get tavernPresetSetDefault => 'Make default';

  @override
  String get tavernPresetUnsetDefault => 'Stop using as default';

  @override
  String get tavernPresetExport => 'Export preset';

  @override
  String get tavernPresetDelete => 'Delete preset';

  @override
  String tavernPresetDeleteTitle(String name) {
    return 'Delete the preset “$name”?';
  }

  @override
  String get tavernPresetDeleteMessage => 'Chats that use it switch to the default preset. It can\'t be brought back.';

  @override
  String tavernPresetImported(String name) {
    return 'Imported “$name”';
  }

  @override
  String tavernPresetImportedWithIssues(String name, int count) {
    return 'Imported “$name”, with $count notes';
  }

  @override
  String tavernPresetImportFailed(String reason) {
    return 'Couldn\'t import: $reason';
  }

  @override
  String get tavernPresetNotText => 'This file isn\'t text';

  @override
  String get tavernPresetsEmptyMessage => 'Import SillyTavern preset JSONs or dsh-preset-enhance share packs.';

  @override
  String get tavernPresetEnvelope => 'Share package';

  @override
  String tavernPresetCount(int count) {
    return '$count';
  }

  @override
  String get tavernRegex => 'Regex';

  @override
  String get tavernRegexImport => 'Import regex';

  @override
  String get tavernRegexOn => 'On';

  @override
  String get tavernRegexOff => 'Off';

  @override
  String get tavernRegexEnable => 'Turn on';

  @override
  String get tavernRegexDisable => 'Turn off';

  @override
  String get tavernRegexExport => 'Export regex';

  @override
  String get tavernRegexDelete => 'Delete regex';

  @override
  String tavernRegexDeleteTitle(String name) {
    return 'Delete the regex “$name”?';
  }

  @override
  String tavernRegexImported(int count) {
    return 'Imported $count regex scripts';
  }

  @override
  String get tavernRegexIncompatible => 'Can\'t run here; skipped';

  @override
  String get tavernRegexEmpty => 'No global regex yet';

  @override
  String get tavernRegexEmptyMessage => 'Regex JSON exported from SillyTavern, one script or a list, can be imported.';

  @override
  String get tavernRegexUnnamed => 'Untitled';

  @override
  String tavernRegexCount(int count) {
    return '$count';
  }

  @override
  String get tavernLorebooks => 'Lorebooks';

  @override
  String get tavernLorebookImport => 'Import lorebook';

  @override
  String get tavernLorebookGlobal => 'Global';

  @override
  String get tavernLorebookBindGlobal => 'Use in every chat';

  @override
  String get tavernLorebookUnbindGlobal => 'Stop using in every chat';

  @override
  String get tavernLorebookExport => 'Export lorebook';

  @override
  String get tavernLorebookDelete => 'Delete lorebook';

  @override
  String tavernLorebookDeleteTitle(String name) {
    return 'Delete the lorebook “$name”?';
  }

  @override
  String get tavernLorebookDeleteMessage => 'Wherever it is bound, it is skipped. It can\'t be brought back.';

  @override
  String tavernLorebookImported(String name, int count) {
    return 'Imported “$name”, $count entries';
  }

  @override
  String get tavernLorebooksEmpty => 'No standalone lorebooks yet';

  @override
  String get tavernLorebooksEmptyMessage => 'Lorebook JSON exported from SillyTavern can be imported.';

  @override
  String tavernLorebookCount(int count) {
    return '$count';
  }

  @override
  String get tavernPresetEdit => 'Edit preset';

  @override
  String get tavernPresetParams => 'Numbers';

  @override
  String get tavernPresetPrompts => 'Prompts, in the order they\'re sent';

  @override
  String get tavernPresetMarker => 'Placeholder';

  @override
  String get tavernPresetPromptsEmpty => 'This preset sets no prompt order; SillyTavern\'s default order is used.';

  @override
  String get tavernReport => 'Import check';

  @override
  String get tavernVerdictUsable => 'Works';

  @override
  String get tavernVerdictPartial => 'Partly works';

  @override
  String get tavernVerdictPreserve => 'Kept, not run';

  @override
  String tavernReportChecked(String time) {
    return 'Checked $time';
  }

  @override
  String get tavernReportStale => 'Changed since this check';

  @override
  String get tavernReportRecheck => 'Check again';

  @override
  String get tavernReportNone => 'Not checked yet';

  @override
  String get tavernReportNoneMessage => 'This was imported before checks existed; check it now.';

  @override
  String get tavernReportCheckNow => 'Check now';

  @override
  String get tavernReportRender0 => 'Suggested display: native';

  @override
  String get tavernReportRender1 => 'Suggested display: a web view in the message';

  @override
  String get tavernReportRender2 => 'Suggested display: a whole-page canvas';

  @override
  String get tavernReportCounts => 'Contains';

  @override
  String get tavernReportFindings => 'Not run, or worth a look';

  @override
  String get tavernReportNoFindings => 'Nothing to look at';

  @override
  String get tavernPresetForChat => 'This chat\'s preset';

  @override
  String get tavernPresetFollow => 'Default';

  @override
  String tavernPresetFollowDefault(String name) {
    return 'Default ($name)';
  }

  @override
  String get tavernPresetPickerEmpty => 'Import presets in Library › Presets to give this chat another.';

  @override
  String get tavernSectionShelf => 'Shelf';

  @override
  String get tavernSectionChats => 'Chats';

  @override
  String get tavernSectionLibrary => 'Library';

  @override
  String get tavernSectionMe => 'Me';

  @override
  String get tavernNoChats => 'No chats yet';

  @override
  String get tavernNoChatsMessage => 'Pick a character from the shelf to start your first story.';

  @override
  String get tavernSettingsGeneration => 'Generation';

  @override
  String get tavernMaxContext => 'Context limit';

  @override
  String get tavernMaxReply => 'Reply limit';

  @override
  String get tavernTemperature => 'Temperature';

  @override
  String get tavernGenerationNote =>
      'Longer context remembers more but costs more per turn (in tokens). Edits the default preset; chats with their own keep theirs.';

  @override
  String get tavernLayout => 'Layout';

  @override
  String get tavernLayoutBubble => 'Bubbles';

  @override
  String get tavernLayoutNovel => 'Novel';

  @override
  String get tavernYou => 'You';

  @override
  String get tavernSearchHint => 'Search characters, creators, tags';

  @override
  String get tavernAllTags => 'All';

  @override
  String get tavernNoMatch => 'No matching characters';

  @override
  String get tavernLayoutVisualNovel => 'Visual novel';

  @override
  String get tavernCharacterDetails => 'Character details';

  @override
  String get tavernChatLayout => 'Layout for this chat';

  @override
  String get tavernFollowSettings => 'Follow tavern settings';

  @override
  String get tavernLog => 'Backlog';

  @override
  String get tavernEditCharacter => 'Edit character';

  @override
  String get tavernNameNeeded => 'A name is needed';

  @override
  String get tavernFieldsBasics => 'Basics';

  @override
  String get tavernFieldNickname => 'Nickname';

  @override
  String get tavernFieldNicknameHelp => 'If set, chats call the character this';

  @override
  String get tavernFieldTags => 'Tags';

  @override
  String get tavernFieldTagsHelp => 'Separate with commas';

  @override
  String get tavernFieldCreator => 'Creator';

  @override
  String get tavernFieldVersion => 'Version';

  @override
  String get tavernFieldDescription => 'Description';

  @override
  String get tavernFieldPersonality => 'Personality';

  @override
  String get tavernFieldScenario => 'Scenario';

  @override
  String tavernGreetingNumber(int n) {
    return 'Greeting $n';
  }

  @override
  String get tavernFieldGreetingsNote => 'A new chat can start from any of these.';

  @override
  String get tavernAddGreeting => 'Add a greeting';

  @override
  String get tavernMoreFields => 'More fields';

  @override
  String get tavernMoreFieldsSubtitle => 'Example dialogue, system prompt, post-history instructions';

  @override
  String get tavernFieldExamples => 'Example dialogue';

  @override
  String get tavernFieldExamplesHelp => 'Start each example with a <START> line';

  @override
  String get tavernFieldPrompts => 'Prompts';

  @override
  String get tavernFieldPromptsNote =>
      'When set, these replace the matching part of the preset; leave empty to use the preset\'s.';

  @override
  String get tavernFieldSystemPrompt => 'System prompt';

  @override
  String get tavernFieldPostHistory => 'Post-history instructions';

  @override
  String get tavernFieldNotesNote => 'For people reading the card; not sent to the model.';

  @override
  String tavernEditKeeps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count extra items (lorebook, extensions…) can’t be edited here—kept intact on save; existing chats stay unchanged.',
      one: '1 extra item (lorebook, extensions…) can’t be edited here—kept intact on save; existing chats stay unchanged.',
    );
    return '$_temp0';
  }

  @override
  String get tavernEditKeepsChats => 'Saving doesn\'t change existing chats.';

  @override
  String get tavernPersonas => 'Personas';

  @override
  String get tavernPersona => 'Persona';

  @override
  String get tavernPersonaNew => 'New persona';

  @override
  String get tavernPersonasEmpty => 'No personas yet';

  @override
  String get tavernPersonasEmptyMessage => 'A persona is who you play—add a name and short bio so characters know you.';

  @override
  String get tavernPersonasNote => 'Long-press to make one the default or delete it.';

  @override
  String get tavernPersonaUnsetDefault => 'Stop using as default';

  @override
  String get tavernPersonaSetDefault => 'Use as default';

  @override
  String tavernPersonaDeleteTitle(String name) {
    return 'Delete “$name”?';
  }

  @override
  String get tavernPersonaDeleteMessage =>
      'Chats that use it switch to the default persona; what\'s already written stays.';

  @override
  String get tavernPersonaEdit => 'Edit persona';

  @override
  String get tavernPersonaPickAvatar => 'Change picture';

  @override
  String get tavernPersonaRemoveAvatar => 'Remove picture';

  @override
  String get tavernPersonaAvatarFailed => 'Couldn\'t use that picture';

  @override
  String get tavernPersonaNameHint => 'What characters call you';

  @override
  String get tavernPersonaDescriptionHelp => 'Who you are, what you\'re like, how you know the character';

  @override
  String get tavernPersonaDescriptionHint => 'e.g. The town\'s new doctor: quiet, always carrying an old leather case.';

  @override
  String get tavernPersonaDefaultSubtitle => 'Chats without their own persona use it';

  @override
  String get tavernPersonaDelete => 'Delete persona';

  @override
  String get tavernPersonaNone => 'No persona';

  @override
  String tavernPersonaAs(String name) {
    return 'As $name';
  }

  @override
  String get tavernPersonaForChat => 'In this chat you are';

  @override
  String get tavernPersonaFollowDefault => 'Use the default';

  @override
  String get tavernPersonasManage => 'Manage personas';

  @override
  String get tavernSettingsYou => 'You';

  @override
  String get tavernDefaultPersona => 'Default persona';

  @override
  String get tavernPersonaNotSet => 'Not set';

  @override
  String get tavernLibraryNone => 'None';

  @override
  String get tavernFieldName => 'Name';

  @override
  String get tavernOpenFailed => 'The tavern couldn\'t open';

  @override
  String get tavernOpenFailedMessage => 'Couldn’t open tavern data. Retry, or restart the app if it persists.';

  @override
  String get tavernExportPng => 'Export card (PNG)';

  @override
  String get tavernExportPngSubtitle => 'SillyTavern and other taverns can import it';

  @override
  String get tavernExportJson => 'Export as JSON';

  @override
  String get tavernExportFailed => 'Couldn\'t export this card';

  @override
  String get tavernInspectTitle => 'What this turn sent';

  @override
  String get tavernInspectMenu => 'See what was sent';

  @override
  String get tavernInspectLatest => 'What the last turn sent';

  @override
  String get tavernInspectNone => 'Nothing recorded';

  @override
  String get tavernInspectNoneMessage =>
      'Greetings, messages from before the engine and sample replies have no record.';

  @override
  String get tavernInspectSummary => 'Summary';

  @override
  String get tavernInspectKind => 'Type';

  @override
  String get tavernTurnSend => 'Send';

  @override
  String get tavernTurnImpersonate => 'Write for me';

  @override
  String get tavernInspectStatus => 'Result';

  @override
  String get tavernInspectPreparing => 'Preparing';

  @override
  String get tavernInspectReady => 'Sent';

  @override
  String get tavernInspectCompleted => 'Done';

  @override
  String get tavernInspectFailed => 'Failed';

  @override
  String get tavernInspectPrompt => 'Prompt';

  @override
  String tavernTokens(int count) {
    return '$count tokens';
  }

  @override
  String tavernTokensAbout(int count) {
    return 'about $count tokens';
  }

  @override
  String get tavernInspectBudget => 'Context budget left';

  @override
  String get tavernInspectUsage => 'Usage the model reported';

  @override
  String get tavernInspectNoUsage => 'Not reported';

  @override
  String tavernInspectUsageValue(int prompt, int hit, int completion) {
    return 'In $prompt (cached $hit) · out $completion';
  }

  @override
  String get tavernInspectCost => 'Estimated cost';

  @override
  String get tavernInspectCostPeak => 'At DeepSeek\'s list prices, peak hours';

  @override
  String get tavernInspectCostOffPeak => 'At DeepSeek\'s list prices, off-peak (half price)';

  @override
  String tavernInspectSegments(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count parts sent', one: '1 part sent');
    return '$_temp0';
  }

  @override
  String get tavernInspectSegmentsNote => 'In the order sent. Tap for the full text; long-press to copy.';

  @override
  String tavernInspectWorld(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count lorebook entries matched',
      one: '1 lorebook entry matched',
    );
    return '$_temp0';
  }

  @override
  String tavernInspectWorldKey(String key) {
    return 'key “$key”';
  }

  @override
  String tavernInspectExcluded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count parts left out',
      one: '1 part left out',
    );
    return '$_temp0';
  }

  @override
  String get tavernExcludeDisabled => 'Turned off';

  @override
  String get tavernExcludeTrigger => 'Not for this kind of turn';

  @override
  String get tavernExcludeHidden => 'Hidden from the model';

  @override
  String get tavernExcludeSystem => 'System message';

  @override
  String get tavernExcludeHistoryBudget => 'Over the context budget';

  @override
  String get tavernExcludeExampleBudget => 'Examples over budget';

  @override
  String get tavernRoleSystem => 'System';

  @override
  String get tavernRoleUser => 'You';

  @override
  String get tavernRoleCharacter => 'Character';

  @override
  String get tavernSourcePreset => 'Preset';

  @override
  String get tavernSourceCard => 'Card';

  @override
  String get tavernSourceWorld => 'Lorebook';

  @override
  String get tavernSourcePersona => 'Persona';

  @override
  String get tavernSourceHistory => 'Chat';

  @override
  String get tavernSourceControl => 'Control';

  @override
  String get tavernWriteForMe => 'Write it for me';

  @override
  String get tavernHide => 'Hide from the model';

  @override
  String get tavernUnhide => 'Show to the model';

  @override
  String get tavernHiddenFromModel => 'The model can\'t see this';

  @override
  String get tavernTrySample => 'Try the sample card';

  @override
  String get tavernImportChats => 'Import chats';

  @override
  String get tavernImportChatsSubtitle => 'SillyTavern .jsonl files, one or several';

  @override
  String get tavernOnlyJsonl => 'Only .jsonl chat files can be imported';

  @override
  String tavernImportChatsFailed(String detail) {
    return 'Couldn\'t import: $detail';
  }

  @override
  String tavernImportedChats(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Imported $count chats',
      one: 'Imported 1 chat',
    );
    return '$_temp0';
  }

  @override
  String get tavernImportNoticesTitle => 'Notes from the import';

  @override
  String get tavernExportChat => 'Export chat';

  @override
  String get tavernExportChatFailed => 'Couldn\'t export this chat';

  @override
  String get tavernLorebook => 'Lorebook';

  @override
  String get tavernLorebookSubtitle => 'The card\'s own entries';

  @override
  String tavernLorebookEntries(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count entries', one: '1 entry');
    return '$_temp0';
  }

  @override
  String get tavernLorebookNote =>
      'When a key comes up in the chat, its entry goes into the prompt; \'Always\' entries go in every time.';

  @override
  String tavernLorebookKeys(String keys) {
    return 'Keys: $keys';
  }

  @override
  String get tavernLorebookConstant => 'Always';

  @override
  String get tavernLorebookOff => 'Off';

  @override
  String get tavernLorebookEmpty => 'This card has no lorebook';

  @override
  String get tavernImportFromFile => 'From a file';

  @override
  String get tavernImportFromFileSubtitle => 'Cards, presets, lorebooks and more, recognized for you';

  @override
  String get tavernImportFromLink => 'From a link';

  @override
  String get tavernImportFromLinkSubtitle => 'Chub, RisuRealm, or a link to the card file';

  @override
  String get tavernLinkInvalid => 'That isn\'t a web address';

  @override
  String get tavernLinkFailed => 'Couldn\'t download it; check the connection or the link';

  @override
  String tavernLinkStatus(int status) {
    return 'Couldn\'t download it (HTTP $status)';
  }

  @override
  String get tavernLinkIsPage =>
      'That’s a web page, not a card file. Chub and RisuRealm pages work directly; elsewhere, paste the .png or .json download link.';

  @override
  String get tavernLinkSiteMissing => 'The site has no such character; it may be deleted or private';

  @override
  String get tavernQuickReplies => 'Quick replies';

  @override
  String get tavernQuickRepliesEmpty => 'No quick replies yet';

  @override
  String get tavernQuickRepliesNote => 'Shown above the input: tap to send, long-press to edit before sending.';

  @override
  String get tavernQuickReplyAdd => 'Add one';

  @override
  String get tavernQuickReplyHint => 'e.g. *looks around for anyone else*';

  @override
  String tavernQuickReplyCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count lines', one: '1 line');
    return '$_temp0';
  }

  @override
  String get tavernEditMessage => 'Edit message';

  @override
  String get tavernBackground => 'Background picture';

  @override
  String get tavernBackgroundNone => 'None';

  @override
  String get tavernBackgroundChange => 'Change';

  @override
  String get tavernBackgroundRemove => 'Remove the picture';

  @override
  String get tavernDice => 'Roll dice';

  @override
  String get tavernDiceCount => 'Dice';

  @override
  String get tavernDiceModifier => 'Modifier';

  @override
  String get tavernDiceFewer => 'One die fewer';

  @override
  String get tavernDiceMore => 'One more die';

  @override
  String get tavernDiceModifierDown => 'Modifier −1';

  @override
  String get tavernDiceModifierUp => 'Modifier +1';

  @override
  String get tavernDiceRoll => 'Roll';

  @override
  String get tavernDiceAgain => 'Roll again';

  @override
  String get tavernDiceUse => 'Put it in the box';

  @override
  String tavernDiceLine(String notation, int total, String working) {
    return '🎲 $notation rolled $total$working';
  }

  @override
  String tavernDiceWorking(String working) {
    return ' ($working)';
  }

  @override
  String get tavernStorybook => 'Storybook';

  @override
  String get tavernStorybookMenu => 'Export as a storybook';

  @override
  String get tavernStorybookTitle => 'Title';

  @override
  String tavernStorybookDefaultTitle(String name) {
    return 'A story with $name';
  }

  @override
  String tavernStorybookByline(String character, String you) {
    return '$character and $you';
  }

  @override
  String get tavernStorybookWhole => 'The whole story';

  @override
  String tavernStorybookWholeNote(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count lines', one: '1 line');
    return '$_temp0; hidden messages are left out.';
  }

  @override
  String get tavernStorybookEpub => 'E-book (EPUB)';

  @override
  String get tavernStorybookText => 'Plain text (TXT)';

  @override
  String get tavernStorybookImage => 'Long image';

  @override
  String get tavernStorybookLatest => 'The latest';

  @override
  String tavernStorybookLines(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count lines', one: '1 line');
    return '$_temp0';
  }

  @override
  String get tavernStorybookSave => 'Save to photos';

  @override
  String get tavernStorybookShare => 'Share the image';

  @override
  String tavernStorybookEarlier(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count earlier lines are',
      one: '1 earlier line is',
    );
    return '$_temp0 left out of the image; export the e-book for all of it.';
  }

  @override
  String tavernStorybookEarlierShort(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count lines', one: '1 line');
    return '… $_temp0 before this …';
  }

  @override
  String get tavernStorybookMadeWith => 'Written in the DSH Go tavern';

  @override
  String get tavernStorybookContents => 'Contents';

  @override
  String tavernStorybookChapter(int n) {
    return 'Chapter $n';
  }

  @override
  String get tavernStorybookSaved => 'Saved to photos';

  @override
  String get tavernStorybookFailed => 'Couldn’t export it; try again';

  @override
  String get tavernLive2d => 'Live2D model';

  @override
  String get tavernLive2dSubtitle => 'Stands in for the card picture in the visual novel layout';

  @override
  String get tavernLive2dNone => 'None';

  @override
  String get tavernLive2dSet => 'Imported';

  @override
  String get tavernLive2dImported => 'Imported. Switch the chat to the visual novel layout to see her.';

  @override
  String get tavernLive2dReplace => 'Replace it';

  @override
  String get tavernLive2dRemove => 'Remove the model';

  @override
  String get tavernLive2dNoRuntime =>
      'No Live2D runtime yet—set up a character in Companion or import a full pack first.';

  @override
  String get tavernTextSize => 'Text size';

  @override
  String get tavernTextSmall => 'S';

  @override
  String get tavernTextMedium => 'M';

  @override
  String get tavernTextLarge => 'L';

  @override
  String get tavernTextHuge => 'XL';

  @override
  String get tavernLineHeight => 'Line spacing';

  @override
  String get tavernLineTight => 'Tight';

  @override
  String get tavernLineNormal => 'Normal';

  @override
  String get tavernLineLoose => 'Loose';

  @override
  String get tavernReadingSample =>
      '*She pushes a clay cup across to you; the firelight jumps in her eyes.*\n\n\"Still on the road this late? The snow won\'t stop tonight. If you\'re travelling, wait for daylight.\"';

  @override
  String get tavernPalette => 'Colours';

  @override
  String get tavernPalettePlain => 'Plain';

  @override
  String get tavernPaletteEmber => 'Warm';

  @override
  String get tavernPaletteOcean => 'Cool';

  @override
  String get tavernPaletteRose => 'Rose';

  @override
  String get tavernTextSpeed => 'Text speed';

  @override
  String get tavernTextSlow => 'Slow';

  @override
  String get tavernTextNormal => 'Medium';

  @override
  String get tavernTextFast => 'Fast';

  @override
  String get tavernTextInstant => 'Instant';

  @override
  String get tavernVnAuto => 'Auto';

  @override
  String get tavernVnSkip => 'Skip';

  @override
  String get tavernStage => 'Stage';

  @override
  String get tavernStageSession => 'This chat';

  @override
  String get tavernSessionUsing => 'In use';

  @override
  String get tavernSessionLook => 'Look';

  @override
  String get tavernSessionMore => 'More';

  @override
  String get tavernAudio => 'Music and sound';

  @override
  String get tavernAudioBgm => 'Music';

  @override
  String get tavernAudioAmbient => 'Sound effects';

  @override
  String get tavernAudioNothing => 'Not playing';

  @override
  String get tavernAudioPlay => 'Play';

  @override
  String get tavernAudioPause => 'Pause';

  @override
  String get tavernAudioMode => 'Play mode';

  @override
  String get tavernAudioModeOne => 'One';

  @override
  String get tavernAudioModeAll => 'All';

  @override
  String get tavernAudioModeShuffle => 'Shuffle';

  @override
  String get tavernAudioModeOnce => 'Once';

  @override
  String get tavernAudioVolume => 'Volume';

  @override
  String get tavernAudioAllow => 'Let the card play';

  @override
  String get tavernAudioAdd => 'Add background music';

  @override
  String get tavernAudioAddTitle => 'Link to the music';

  @override
  String get tavernAudioAddNote => 'Paste a direct audio URL (mp3, ogg…) to add it to this chat’s BGM list.';

  @override
  String get tavernAudioAddConfirm => 'Add';

  @override
  String get tavernAudioAddInvalid => 'Starts with http:// or https://';

  @override
  String get tavernStageState => 'State';

  @override
  String get tavernStageDirector => 'Director';

  @override
  String get tavernStageTurn => 'This turn';

  @override
  String get tavernStageStateEmpty => 'This card keeps no state yet';

  @override
  String get tavernStageStateNote => 'When a card defines its state, relations, numbers and belongings show here.';

  @override
  String get tavernStageDirectorEmpty => 'No director yet';

  @override
  String get tavernStageDirectorNote =>
      'The director reads the story, leaves the next turn a hint and offers three suggestions over the box.';

  @override
  String get tavernStageTurnNone => 'No turn to look at yet';

  @override
  String get tavernStageTokensIn => 'Prompt';

  @override
  String get tavernStageCache => 'Cache hit';

  @override
  String get tavernStageTokensOut => 'Reply';

  @override
  String get tavernStageWorld => 'Lorebook entries this turn';

  @override
  String get tavernStageWorldNone => 'No entry came up this turn';

  @override
  String get tavernStageInspect => 'See the whole inspection';

  @override
  String get tavernLorebookNone => 'None';

  @override
  String get tavernLorebooksBound => 'Bound lorebooks';

  @override
  String get tavernLorebooksBoundCharacter => 'Used in every chat with this character';

  @override
  String get tavernLorebooksBoundPersona => 'Used in every chat where you\'re this persona';

  @override
  String get tavernLorebookForChat => 'Lorebooks for this chat';

  @override
  String tavernLorebookForCharacter(String name) {
    return 'Lorebooks for $name';
  }

  @override
  String tavernLorebookForPersona(String name) {
    return 'Lorebooks as $name';
  }

  @override
  String get tavernLorebookChatNote => 'This chat only. Global ones are on in every chat.';

  @override
  String get tavernLorebookCharacterNote =>
      'Every chat with this character uses these, along with the card\'s own lorebook.';

  @override
  String get tavernLorebookPersonaNote => 'Every chat where you\'re this persona uses these.';

  @override
  String get tavernLorebookPickEmpty => 'No lorebooks in the library yet';

  @override
  String get tavernLorebookOpenLibrary => 'Import one in the library';

  @override
  String get tavernLorebookMissing => 'A deleted lorebook';

  @override
  String get tavernLorebookMissingSubtitle => 'Still bound and skipped when replying; turn off to unbind';

  @override
  String get tavernPresetOrder => 'Reorder';

  @override
  String get tavernPresetOrderNote =>
      'Drag handles on the right to reorder. Prompts send top to bottom; disabled items stay in place.';

  @override
  String get tavernPresetPromptOff => 'Off';

  @override
  String get tavernPrefill => 'Prefill';

  @override
  String get tavernPrefillOn => 'Start the reply with this';

  @override
  String get tavernPrefillOnSubtitle => 'The model writes on from it';

  @override
  String get tavernPrefillText => 'Opening text';

  @override
  String get tavernPrefillTextEmpty => 'Not written yet';

  @override
  String get tavernPrefillTarget => 'Goes in';

  @override
  String get tavernPrefillContent => 'Reply';

  @override
  String get tavernPrefillReasoning => 'Thinking';

  @override
  String get tavernPrefillNote =>
      '“Thinking” applies only with thinking on (otherwise goes to reply). Skipped when continuing.';

  @override
  String get tavernPresetPromptEmpty => 'Empty';

  @override
  String tavernThinkingSeconds(int seconds) {
    return '${seconds}s';
  }

  @override
  String tavernDeletedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Deleted $count messages',
      one: 'Deleted 1 message',
    );
    return '$_temp0';
  }

  @override
  String get tavernDeleteFromUndoable =>
      'From this one to the latest, with their alternatives and branches. You can undo for a few seconds after.';

  @override
  String get tavernUndoFailed => 'Couldn\'t undo';

  @override
  String get tavernShowUsage => 'Show usage and cost under each reply';

  @override
  String get tavernShowUsageSubtitle => 'Shows input/output tokens, plus peak/off-peak cost estimates for DeepSeek';

  @override
  String tavernUsageLine(int input, int output) {
    final intl.NumberFormat inputNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String inputString = inputNumberFormat.format(input);
    final intl.NumberFormat outputNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String outputString = outputNumberFormat.format(output);

    return 'In $inputString · out $outputString';
  }

  @override
  String tavernUsageLineCached(int input, int cached, int output) {
    final intl.NumberFormat inputNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String inputString = inputNumberFormat.format(input);
    final intl.NumberFormat cachedNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String cachedString = cachedNumberFormat.format(cached);
    final intl.NumberFormat outputNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String outputString = outputNumberFormat.format(output);

    return 'In $inputString ($cachedString cached) · out $outputString';
  }

  @override
  String tavernUsageCost(String usd) {
    return 'about $usd';
  }

  @override
  String tavernUsageCostUnder(String usd) {
    return 'under $usd';
  }

  @override
  String get tavernCostAlert => 'Per-turn cost reminder';

  @override
  String get tavernCostAlertSubtitle =>
      'Warns above the input when a DeepSeek turn’s estimated cost exceeds this (other models aren’t estimated)';

  @override
  String get tavernCostAlertOff => 'Off';

  @override
  String tavernCostAlertNotice(String cost, String line) {
    return 'This turn cost $cost, over your reminder line of $line';
  }

  @override
  String get tavernSearchChat => 'Search this chat';

  @override
  String get tavernSearchChatHint => 'A line, a word';

  @override
  String get tavernSearchChatIdle =>
      'Searches all branches and hidden messages (excluding thinking). Tap any hit to read.';

  @override
  String tavernSearchChatNone(String query) {
    return 'Nothing found for “$query”';
  }

  @override
  String tavernSearchChatFound(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count found, newest first',
      one: '1 found',
    );
    return '$_temp0';
  }

  @override
  String get tavernDeleteOne => 'Delete just this one';

  @override
  String get tavernDeleteOneTitle => 'Delete just this message?';

  @override
  String get tavernDeleteOneMessage =>
      'The messages after it stay, joined to the one before it. This can\'t be undone.';

  @override
  String get tavernLorebookAdd => 'Add an entry';

  @override
  String get tavernLorebookStart => 'No lorebook yet. Add an entry to inject lore whenever its keywords come up.';

  @override
  String get tavernLorebookEntryNew => 'New entry';

  @override
  String get tavernLorebookEntryEdit => 'Edit entry';

  @override
  String get tavernLorebookFieldName => 'Entry name';

  @override
  String get tavernLorebookFieldNameHelp => 'Only for you, to find it by; not sent to the model.';

  @override
  String get tavernLorebookFieldKeys => 'Keys';

  @override
  String get tavernLorebookFieldKeysHelp =>
      'When a chat mentions any of these, the text goes into the prompt. Separate with commas.';

  @override
  String get tavernLorebookFieldSecondary => 'Secondary keys';

  @override
  String get tavernLorebookFieldSecondaryHelp => 'If filled, the entry is also checked against them as set below.';

  @override
  String get tavernLorebookFieldContent => 'Text';

  @override
  String get tavernLorebookFieldConstantSubtitle => 'Always included, keys or not';

  @override
  String get tavernLorebookFieldEnabled => 'On';

  @override
  String get tavernLorebookFieldPosition => 'Goes';

  @override
  String get tavernLorebookBeforeChar => 'Before the character';

  @override
  String get tavernLorebookAfterChar => 'After the character';

  @override
  String get tavernLorebookFieldOrder => 'Order';

  @override
  String get tavernLorebookFieldOrderHelp => 'Higher numbers come first, and go in first.';

  @override
  String get tavernLorebookEntryDelete => 'Delete this entry';

  @override
  String tavernLorebookEntryDeleteTitle(String name) {
    return 'Delete the entry “$name”?';
  }

  @override
  String get tavernLorebookEntryDeleteMessage => 'It goes from the card for good.';

  @override
  String get tavernNarrator => 'Narrator';

  @override
  String get tavernSendOptions => 'Other ways to send';

  @override
  String get tavernSendOnly => 'Send without a reply';

  @override
  String get tavernNarrate => 'Send as narration';

  @override
  String get tavernSendFailed => 'Couldn\'t send';

  @override
  String get tavernStateVariables => 'Variables';

  @override
  String get tavernStateVariablesNote =>
      'Variables saved by macros like {{setvar}}, as of the current message. Tap one to see or change it.';

  @override
  String get tavernData => 'Data';

  @override
  String get tavernBackup => 'Back up the whole tavern';

  @override
  String get tavernBackupSubtitle => 'Cards, chats, presets, lorebooks, personas and settings, in one zip';

  @override
  String get tavernBackingUp => 'Backing up…';

  @override
  String tavernBackedUp(int count, String size) {
    return 'Backed up: $count files, $size';
  }

  @override
  String tavernBackupFailed(String error) {
    return 'Couldn\'t back up: $error';
  }

  @override
  String get tavernRestore => 'Restore from a backup';

  @override
  String get tavernRestoreSubtitle => 'Replace this tavern with a backup';

  @override
  String get tavernRestoreTitle => 'Replace this tavern with this backup?';

  @override
  String get tavernRestoreMessage =>
      'Replaces all current cards, chats, presets, and settings (back up first if needed). A bad backup leaves current data untouched.';

  @override
  String get tavernRestoreAction => 'Restore';

  @override
  String get tavernRestoring => 'Restoring…';

  @override
  String tavernRestored(int count) {
    return 'Restored: $count files';
  }

  @override
  String tavernRestoreFailed(String error) {
    return 'Couldn\'t restore; nothing here changed: $error';
  }

  @override
  String get tavernLoreTest => 'Try it';

  @override
  String get tavernLoreTestTitle => 'Try the lorebook';

  @override
  String get tavernLoreTestInput => 'Say something';

  @override
  String get tavernLoreTestHint => 'A line you\'d expect to bring an entry in';

  @override
  String get tavernLoreTestNote =>
      'Tests this line plus always-on entries only (ignores history, sticky, and cooldown). No model call.';

  @override
  String tavernLoreTestHits(int count) {
    return 'Goes into the prompt ($count)';
  }

  @override
  String get tavernLoreTestNone => 'This line brings in no entry.';

  @override
  String get tavernLoreTestOverflow => 'Over the lorebook budget; the later entries were left out.';

  @override
  String tavernLoreTestFailed(String error) {
    return 'Couldn\'t try it: $error';
  }

  @override
  String tavernLoreReasonKeys(String keys) {
    return 'Keyword $keys';
  }

  @override
  String get tavernLoreReasonSticky => 'Sticky, still on';

  @override
  String get tavernLoreReasonDecorator => 'Decorator';

  @override
  String tavernLoreAtDepth(int depth) {
    return 'At depth $depth';
  }

  @override
  String get tavernLoreNearNote => 'By the author\'s note';

  @override
  String get tavernLoreNearExamples => 'By the example dialogue';

  @override
  String get tavernLoreOutlet => 'Outlet';

  @override
  String tavernLoreOrder(String order) {
    return 'Order $order';
  }

  @override
  String get tavernBranches => 'Branches';

  @override
  String get tavernBranchesNote =>
      'Each row is a branch; indented rows fork from the end of the row above. Tap to switch or rename; inactive branches can be deleted.';

  @override
  String get tavernBranchesEmpty => 'No messages in this chat yet.';

  @override
  String tavernBranchCount(int count) {
    return '$count messages';
  }

  @override
  String tavernBranchUntil(String text) {
    return 'to “$text”';
  }

  @override
  String get tavernBranchCurrent => 'Current';

  @override
  String get tavernBranchSwitch => 'Switch to this branch';

  @override
  String get tavernBranchSwitchSubtitle => 'Carries on where it last left off';

  @override
  String get tavernBranchName => 'Name this branch';

  @override
  String get tavernBranchRename => 'Rename';

  @override
  String get tavernBranchNameHint => 'e.g. The cellar route';

  @override
  String get tavernBranchNameCaption => 'Only for you, to find it again; leave empty to remove it.';

  @override
  String get tavernBranchSwitched => 'Switched to this branch';

  @override
  String tavernBranchFailed(String error) {
    return 'Couldn\'t do that: $error';
  }

  @override
  String get tavernCardTheme => 'Use the card\'s own look';

  @override
  String get tavernCardThemeSubtitle =>
      'The accent, name colours, layout and background a card sets; off, this page decides';

  @override
  String get tavernShelfSort => 'Sort';

  @override
  String get tavernShelfOrderRecent => 'Recently played';

  @override
  String get tavernShelfOrderName => 'Name';

  @override
  String get tavernShelfOrderImported => 'Recently imported';

  @override
  String get tavernFavorite => 'Favorite';

  @override
  String get tavernUnfavorite => 'Remove from favorites';

  @override
  String get tavernFavorited => 'Favorite';

  @override
  String get tavernChatSearchHint => 'Search chats: who, title, last line';

  @override
  String get tavernNoChatMatch => 'No matching chats';

  @override
  String get tavernCharacterTabChats => 'Chats';

  @override
  String get tavernCharacterTabCard => 'Card';

  @override
  String get tavernCharacterTabSetup => 'Setup';

  @override
  String get tavernCharacterNoDefinition => 'This card has no definition or notes.';

  @override
  String get tavernNovelIndent => 'Indent paragraphs in 小说';

  @override
  String get tavernNovelIndentSubtitle => 'Each paragraph opens two characters in, as in a book';

  @override
  String get tavernShelfSelect => 'Select';

  @override
  String tavernShelfPicked(int count) {
    return '$count selected';
  }

  @override
  String get tavernShelfExport => 'Export the selected cards';

  @override
  String tavernDeleteCharactersTitle(int count) {
    return 'Delete these $count characters?';
  }

  @override
  String get tavernQuickRepliesAll => 'All';

  @override
  String get tavernQuickRepliesManage => 'Manage quick replies';

  @override
  String tavernSpeakNext(String name) {
    return 'Let $name go on';
  }

  @override
  String get tavernSettingsConnection => 'Model & connection';

  @override
  String get tavernDefaultPreset => 'Default preset';

  @override
  String get tavernDefaultPresetPick => 'The preset new chats use';

  @override
  String tavernGenerationInPreset(String name) {
    return 'Change $name\'s settings';
  }

  @override
  String tavernGenerationPresetNote(String name) {
    return 'New chats use “$name”—edit context, reply length, and temperature there. Chats with their own preset keep theirs.';
  }

  @override
  String get tavernStorage => 'Storage';

  @override
  String get tavernStorageCounting => 'Counting…';

  @override
  String get tavernStorageCharacters => 'Character cards';

  @override
  String get tavernStorageChats => 'Chats, presets and personas';

  @override
  String get tavernStorageLive2d => 'Live2D figures';

  @override
  String get tavernStorageOther => 'Backgrounds, lorebooks, regex and settings';

  @override
  String get tavernStorageNote =>
      'Stored on this device only—back up the tavern before switching phones or uninstalling.';

  @override
  String get tavernDefaultPresetEmpty => 'Import presets in Library › Presets to pick another.';

  @override
  String tavernQuickRepliesAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Added $count quick replies',
      one: 'Added 1 quick reply',
    );
    return '$_temp0';
  }

  @override
  String tavernQuickRepliesAddedSkipped(int count, int skipped) {
    return 'Added $count quick replies; $skipped were ST slash commands and left out';
  }

  @override
  String get tavernImportChatNoName => 'This chat doesn\'t say whose it is; import it from the character\'s page';

  @override
  String tavernImportChatNoCharacter(String name) {
    return 'No single “$name” on the shelf; import this chat from the character\'s page';
  }

  @override
  String tavernImportedChatsTo(int count, String name) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Imported $count chats to “$name”',
      one: 'Imported 1 chat to “$name”',
    );
    return '$_temp0';
  }

  @override
  String tavernImportUnknown(String name) {
    return 'Can\'t tell what $name is';
  }

  @override
  String tavernImportFileFailed(String name, String reason) {
    return 'Couldn\'t import $name: $reason';
  }

  @override
  String get tavernIslands => 'Web pages in messages';

  @override
  String get tavernIslandsSubtitle =>
      'Renders a card’s HTML/CSS (status bars, panels) in an isolated web view; off shows plain text';

  @override
  String get tavernSettingsSafety => 'Safety';

  @override
  String get tavernIslandNoScripts => 'No card scripts in those pages';

  @override
  String get tavernSPresetExternal => 'Presets load their own SPreset';

  @override
  String get tavernSPresetExternalSubtitle =>
      'Uses built-in SPreset without external scripts by default; turn on to load the preset’s own';

  @override
  String get tavernIslandNoScriptsSubtitle =>
      'The card\'s own JavaScript doesn\'t run; status bars that need it stay still';

  @override
  String get tavernIslandOffline => 'Keep those pages offline';

  @override
  String get tavernIslandOfflineSubtitle =>
      'Only pictures and fonts inside the card; nothing is loaded from the internet';

  @override
  String get tavernSessionUsage => 'This chat\'s usage';

  @override
  String tavernSessionUsageNote(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count replies on this branch',
      one: '1 reply on this branch',
    );
    return '$_temp0, added up; replaced alternatives not counted';
  }

  @override
  String get tavernSessionUsageNone => 'The model hasn\'t reported any usage yet';

  @override
  String tavernSessionUsageCost(String usd) {
    return '≈ $usd at DeepSeek peak/off-peak rates (estimates run slightly high on all-day off-peak holidays)';
  }

  @override
  String tavernStageCost(String usd) {
    return 'About $usd at DeepSeek\'s list prices';
  }

  @override
  String tavernSessionUsageUnpriced(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count replies used a model not on the price list and aren\'t in the cost',
      one: '1 reply used a model not on the price list and isn\'t in the cost',
    );
    return '$_temp0';
  }

  @override
  String get tavernComposerNoKey => 'Set up a model to begin';

  @override
  String get tavernWriteOwn => 'Write your own character';

  @override
  String get tavernWriteOwnSubtitle => 'Start from a blank card';

  @override
  String get tavernNewCharacterName => 'New character';

  @override
  String get tavernSearchGoTo => 'Go to it in the chat';

  @override
  String get tavernBookmarks => 'Bookmarks';

  @override
  String get tavernBookmarkAdd => 'Bookmark';

  @override
  String get tavernBookmarkRemove => 'Remove bookmark';

  @override
  String get tavernBookmarkAdded => 'Bookmarked; find it in Stage › This chat › Bookmarks';

  @override
  String get tavernBookmarkRemoved => 'Bookmark removed';

  @override
  String get tavernBookmarksEmpty => 'No bookmarks yet';

  @override
  String get tavernBookmarksEmptyMessage => 'Long-press a message and choose Bookmark';

  @override
  String get tavernBookmarkGone => 'That line is gone; its bookmark was removed';

  @override
  String get tavernUsageStats => 'Usage';

  @override
  String get tavernUsageStatsSubtitle => 'How many tokens each chat has taken, and about what it cost';

  @override
  String get tavernUsageAllNote =>
      'Replies on every chat\'s current line, added up; replaced alternatives aren\'t counted';

  @override
  String tavernUsageChatReplies(int count, String completion) {
    return '$count replies · $completion out';
  }

  @override
  String get tavernSlashNoReply => 'There\'s no reply to do that to yet';

  @override
  String get tavernRegexTest => 'Try it';

  @override
  String get tavernRegexTestFind => 'Find';

  @override
  String get tavernRegexTestReplace => 'Replace with';

  @override
  String get tavernRegexTestInput => 'Some text';

  @override
  String get tavernRegexTestHint => 'Paste a reply to try it on';

  @override
  String get tavernRegexTestNote => 'Tests this rule locally regardless of scope or toggle. No model call.';

  @override
  String get tavernRegexTestMacros => 'Macros like {{char}} are not filled in here; they are taken as written.';

  @override
  String get tavernRegexTestNone => 'No match; the text stays as it is';

  @override
  String tavernRegexTestResult(int count) {
    return 'After ($count replaced)';
  }

  @override
  String tavernRegexTestFailed(String reason) {
    return 'Could not try it: $reason';
  }

  @override
  String get tavernStateNote =>
      'As of the current message. Tap one to see or change it; changes go back with this message.';

  @override
  String get tavernStatePreview => 'Nothing saved yet; these are the starting values.';

  @override
  String get tavernStateChanged => 'changed';

  @override
  String get tavernStateHidden => 'Spoiler · tap to see';

  @override
  String get tavernStateWhole => 'All of it';

  @override
  String get tavernStateEdit => 'Change';

  @override
  String get tavernStateEditText => 'The text is kept as written';

  @override
  String get tavernStateEditJson => 'Write JSON: a number, true / false, \"quoted text\", […], {…}';

  @override
  String get tavernStateEditBad => 'That is not valid JSON; nothing changed';

  @override
  String get tavernStateEditSaved => 'Changed';

  @override
  String get tavernStateEditSame => 'It was already that';

  @override
  String tavernStateEditRefused(String reason) {
    return 'Not changed: $reason';
  }

  @override
  String get tavernDirectorAuto => 'Director runs on its own';

  @override
  String get tavernDirectorAutoNote =>
      'This chat only. Every few turns the model is asked once more, which uses a little more.';

  @override
  String get tavernDirectorRun => 'Ask the director now';

  @override
  String get tavernDirectorRunning => 'The director is thinking…';

  @override
  String get tavernDirectorBeat => 'The next beat';

  @override
  String get tavernDirectorSuggestions => 'You might…';

  @override
  String get tavernDirectorSuggestionsNote => 'Tap one to put it in the box';

  @override
  String get tavernDirectorNotes => 'The director\'s notes';

  @override
  String get tavernDirectorStale => 'Thought out for an earlier moment; kept to read.';

  @override
  String tavernDirectorFailed(String reason) {
    return 'The last try did not work: $reason';
  }

  @override
  String tavernDirectorRunFailed(String reason) {
    return 'Could not do that: $reason';
  }

  @override
  String get tavernBranchHere => 'Branch from here';

  @override
  String get tavernBranchedHere => 'Back to this message; what came after is kept in Branches';

  @override
  String get tavernBranchHereFailed => 'Could not go back to this message';

  @override
  String tavernStateItems(int count) {
    return '$count items';
  }

  @override
  String get tavernStateSearch => 'Search the values';

  @override
  String get tavernStateNoMatch => 'Nothing matches';

  @override
  String get tavernRuns => 'Background log';

  @override
  String get tavernRunsNote =>
      'Logs state edits, director runs, card events, and story steps (newest first, up to 100). Tap for raw details.';

  @override
  String get tavernRunsEmpty => 'Nothing yet';

  @override
  String get tavernRunsEmptyMessage => 'Changes to the state and director runs show up here.';

  @override
  String get tavernRunUser => 'You';

  @override
  String get tavernRunModel => 'The model';

  @override
  String get tavernRunRules => 'Card rules';

  @override
  String get tavernRunStopped => 'Turn cut off';

  @override
  String get tavernRunDirector => 'Director';

  @override
  String get tavernRunDirectorFailed => 'Director failed';

  @override
  String get tavernRunEvent => 'Card event';

  @override
  String get tavernRunStory => 'Story';

  @override
  String get tavernRunSecret => 'Secret';

  @override
  String get tavernRunNotKept => 'Not kept';

  @override
  String get tavernRunGone => 'Its message is gone';

  @override
  String tavernRunMore(int count) {
    return 'and $count more';
  }

  @override
  String get tavernInspectCache => 'Cache';

  @override
  String get tavernInspectCacheKept => 'Same start as the last turn';

  @override
  String tavernInspectCacheBroken(int index) {
    return 'Changed from part $index';
  }

  @override
  String tavernInspectCacheMiss(int tokens) {
    return 'Cache miss from here (~$tokens tokens; earlier parts matched). Usually a top lorebook entry changed.';
  }

  @override
  String get tavernInspectCacheBreak => 'The cache breaks here';

  @override
  String get tavernPaletteSt => 'ST';

  @override
  String tavernStTheme(String name) {
    return 'ST theme: $name';
  }

  @override
  String get tavernStThemeNote =>
      'With “ST” colors, quotes and *actions* use its palette (auto-adjusted if too faint).';

  @override
  String get tavernStThemeImport => 'Import an ST theme';

  @override
  String get tavernStThemeImportNote =>
      'Takes the quote and italics colours, and its custom CSS, from a theme file exported from SillyTavern.';

  @override
  String get tavernStThemeCss => 'Use its custom CSS';

  @override
  String get tavernStThemeCssSubtitle =>
      'Applies to the whole-page canvas under “ST” colors. Turn off if layout breaks—colors stay.';

  @override
  String get tavernStThemeRemove => 'Remove';

  @override
  String tavernStThemeImported(String name) {
    return 'Now using the colours of the ST theme “$name”';
  }

  @override
  String tavernStThemeNoColors(String name) {
    return '“$name” has no quote or italics colour or custom CSS to use';
  }

  @override
  String get tavernPromptContent => 'Content';

  @override
  String get tavernPromptRole => 'Spoken as';

  @override
  String get tavernPromptRoleSystem => 'System';

  @override
  String get tavernPromptRoleUser => 'User';

  @override
  String get tavernPromptRoleAssistant => 'Assistant';

  @override
  String get tavernPromptPosition => 'Position';

  @override
  String get tavernPromptRelative => 'In order';

  @override
  String get tavernPromptInChat => 'In chat';

  @override
  String get tavernPromptDepth => 'Depth';

  @override
  String tavernPromptDepthNote(int depth) {
    return 'Inserts $depth messages from the end (0 = very end), like ST’s In-Chat.';
  }

  @override
  String get tavernPromptRelativeNote => 'Sent where the preset\'s order puts it, as ST\'s Relative does.';

  @override
  String tavernPromptPlace(int depth) {
    return 'In chat · depth $depth';
  }

  @override
  String get tavernPromptOrder => 'Order at this depth';

  @override
  String get tavernPromptOrderNote => 'When several sit at one depth, the smaller number comes first (100 by default).';

  @override
  String get tavernPromptForbid => 'Keep the card from replacing it';

  @override
  String get tavernPromptForbidMain => 'A card\'s own system prompt won\'t replace this one.';

  @override
  String get tavernPromptForbidJailbreak => 'A card\'s own post-history instructions won\'t replace this one.';

  @override
  String get tavernLoreCommon => 'Common';

  @override
  String get tavernLoreMore => 'More';

  @override
  String get tavernLorePosAnTop => 'Before author\'s note';

  @override
  String get tavernLorePosAnBottom => 'After author\'s note';

  @override
  String get tavernLorePosExampleTop => 'Before examples';

  @override
  String get tavernLorePosExampleBottom => 'After examples';

  @override
  String get tavernLorePosOutlet => 'Outlet';

  @override
  String get tavernLoreLogic => 'How secondary keys count';

  @override
  String get tavernLoreLogicAndAny => 'Any';

  @override
  String get tavernLoreLogicAndAll => 'All';

  @override
  String get tavernLoreLogicNotAny => 'None';

  @override
  String get tavernLoreLogicNotAll => 'Not all';

  @override
  String get tavernLoreProbability => 'Chance';

  @override
  String get tavernLoreCase => 'Case-sensitive';

  @override
  String get tavernLoreWhole => 'Whole words';

  @override
  String get tavernLoreDefault => 'Default';

  @override
  String get tavernLoreYes => 'Yes';

  @override
  String get tavernLoreNo => 'No';

  @override
  String get tavernLorePosDepth => 'At depth';

  @override
  String get tavernLibraryBookOpen => 'Entries';

  @override
  String get tavernLibraryBookNote =>
      'Changes are written back to this book; wherever it is bound uses them from the next turn.';

  @override
  String get tavernBranchDelete => 'Delete this branch';

  @override
  String get tavernBranchDeleteTitle => 'Delete this branch?';

  @override
  String tavernBranchDeleteMessage(int count) {
    return 'Deletes $count messages on this branch and its forks (undoable briefly). Your active line stays untouched.';
  }

  @override
  String tavernLetterFrom(String from) {
    return 'A letter from $from';
  }

  @override
  String get tavernLetter => 'A letter';

  @override
  String get tavernComponentMore => 'Show all';

  @override
  String get tavernComponentLess => 'Show less';

  @override
  String get tavernItemTaken => 'Got';

  @override
  String get tavernClue => 'Clue';

  @override
  String tavernPhoneFrom(String from) {
    return 'Message from $from';
  }

  @override
  String get tavernPhoneMessage => 'A message';

  @override
  String tavernRollCheck(String skill) {
    return 'Check: $skill';
  }

  @override
  String get tavernRoll => 'Roll';

  @override
  String get tavernRollSuccess => 'Success';

  @override
  String get tavernRollFailure => 'Failure';

  @override
  String get tavernGameHere => 'A mini-game goes here; it can\'t be played here yet';

  @override
  String tavernCanvasReplied(String name) {
    return '$name replied';
  }

  @override
  String get tavernMvuIssues => 'This card\'s variables hit a problem';

  @override
  String get tavernMvuUnfinished => 'This message\'s variables were not fully updated; its text is kept';

  @override
  String get tavernRegexEdit => 'Edit rule';

  @override
  String get tavernRegexFieldName => 'Name';

  @override
  String get tavernRegexFieldFindHelp => 'Written /pattern/flags, e.g. /(hi|bye)/gi';

  @override
  String get tavernRegexFieldReplaceHelp => '\$1 is the first group; {{match}} is the whole match';

  @override
  String get tavernRegexFieldTrim => 'Trim out first';

  @override
  String get tavernRegexFieldTrimHelp => 'One per line, cut from the match before it is replaced';

  @override
  String get tavernRegexPlacement => 'Applies to';

  @override
  String get tavernRegexPlaceUser => 'Your messages';

  @override
  String get tavernRegexPlaceAi => 'Replies';

  @override
  String get tavernRegexPlaceSlash => 'Slash commands';

  @override
  String get tavernRegexPlaceWorld => 'World info';

  @override
  String get tavernRegexPlaceReasoning => 'Reasoning';

  @override
  String get tavernRegexPhase => 'Changes';

  @override
  String get tavernRegexPhaseWrite => 'The text';

  @override
  String get tavernRegexPhaseDisplay => 'Display';

  @override
  String get tavernRegexPhasePrompt => 'Prompt';

  @override
  String get tavernRegexPhaseBoth => 'Both';

  @override
  String get tavernRegexPhaseNote =>
      'The text: rewrites the saved message. Display: only what you see. Prompt: only what is sent to the model.';

  @override
  String get tavernRegexMinDepth => 'From depth';

  @override
  String get tavernRegexMaxDepth => 'To depth';

  @override
  String get tavernRegexDepthHelp => 'Empty means any; 0 is the newest message';

  @override
  String get tavernRegexSubstitute => 'Macros in the pattern';

  @override
  String get tavernRegexSubstituteNone => 'Leave';

  @override
  String get tavernRegexSubstituteRaw => 'Expand';

  @override
  String get tavernRegexSubstituteEscaped => 'Expand escaped';

  @override
  String get tavernRegexRunOnEdit => 'Also when a message is edited';

  @override
  String get tavernRegexFieldEnabled => 'Use this rule';

  @override
  String get tavernRegexSavedIncompatible => 'Saved. This rule can\'t run here, so it is skipped';

  @override
  String get tavernRegexGone => 'This rule is gone; go back to the list';

  @override
  String get tavernRegexDeferred => 'It uses macros; whether it runs is known only when it does';

  @override
  String get tavernRegexTryDraft => 'Try it as filled in';

  @override
  String get tavernRegexDepthAny => 'Any';

  @override
  String get tavernCanvas => 'Whole-page canvas (trial)';

  @override
  String tavernCardScriptsHint(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count card scripts need Whole-page canvas',
      one: '1 card script needs Whole-page canvas',
    );
    return '$_temp0';
  }

  @override
  String get tavernCardScriptsHintAction => 'Turn on';

  @override
  String get tavernRender => 'How it shows';

  @override
  String get tavernRenderSubtitle =>
      'Applies to this character’s 1-on-1 chats. Styling needs web view or canvas; scripts run on canvas only';

  @override
  String get tavernRenderText => 'Text';

  @override
  String get tavernRenderIslands => 'Pages';

  @override
  String get tavernRenderCanvas => 'Canvas';

  @override
  String get tavernCanvasSubtitle =>
      'Renders the whole chat as one ST-style web page so styles span messages and card scripts run (toggle script blocking above to disable). Unused in visual novel mode.';

  @override
  String get tavernCanvasReloaded => 'The page reloaded';

  @override
  String get tavernLowPower => 'Power-saving pages';

  @override
  String get tavernLowPowerSubtitle => 'No blur or looping animations in cards\' web pages, so the phone runs smoother';

  @override
  String tavernGroupSpeaking(String name) {
    return '$name is speaking';
  }

  @override
  String tavernGroupThen(String names) {
    return 'then $names';
  }

  @override
  String get tavernGroupNoSpeakers => 'No one took this turn. Tap a name above to have them speak.';

  @override
  String get tavernGroupSpeakNext => 'Let them go on';

  @override
  String get tavernGroupNew => 'New group chat';

  @override
  String get tavernGroupMembers => 'Who\'s in it';

  @override
  String get tavernGroupMembersNote => 'In the order picked; the first one hosts.';

  @override
  String get tavernGroupHost => 'Host';

  @override
  String get tavernGroupTitle => 'Name';

  @override
  String get tavernGroupActivation => 'Taking turns';

  @override
  String get tavernGroupNatural => 'Natural';

  @override
  String get tavernGroupListOrder => 'In order';

  @override
  String get tavernGroupRandom => 'Random';

  @override
  String get tavernGroupManual => 'Manual';

  @override
  String get tavernGroupDirector => 'Director';

  @override
  String get tavernGroupNaturalNote =>
      'As SillyTavern does: whoever is named speaks first, the rest by how talkative each is.';

  @override
  String get tavernGroupListOrderNote => 'Each turn goes down the list from the top (the muted are skipped).';

  @override
  String get tavernGroupRandomNote => 'Each turn picks one who hasn\'t spoken since your last line.';

  @override
  String get tavernGroupManualNote => 'No one speaks on their own; tap a name above the box to have them speak.';

  @override
  String get tavernGroupDirectorNote => 'The director picks who speaks next, as the story goes.';

  @override
  String get tavernGroupPickTwo => 'Pick at least two';

  @override
  String tavernGroupCreate(int count) {
    return 'Create ($count)';
  }

  @override
  String tavernGroupCreateFailed(String reason) {
    return 'Couldn\'t create the group: $reason';
  }

  @override
  String get tavernGroupTag => 'Group';

  @override
  String tavernGroupMemberCount(int count) {
    return '$count members';
  }

  @override
  String get tavernGroupSettings => 'Group settings';

  @override
  String get tavernGroupMaxSpeakers => 'Most per turn';

  @override
  String get tavernGroupSelfResponses => 'May answer themselves';

  @override
  String get tavernGroupSelfResponsesNote => 'Whoever spoke last may speak again this turn.';

  @override
  String tavernGroupHostNote(String name) {
    return 'Hosted by $name: the story\'s shared state lives on that card.';
  }

  @override
  String get tavernGroupMuted => 'Muted';

  @override
  String get tavernGroupMutedNote => 'Won\'t speak on their own; still speaks when named.';

  @override
  String get tavernGroupTalkativeness => 'Talkativeness';

  @override
  String get tavernGroupTalkativenessNote => 'In natural turns, the higher, the likelier to speak.';

  @override
  String get tavernGroupHelperModel => 'Helper model';

  @override
  String get tavernGroupHelperModelNote =>
      'Great for side characters: auto uses DeepSeek Flash (no thinking), or the main model elsewhere.';

  @override
  String get tavernGroupMoveUp => 'Move up';

  @override
  String get tavernGroupMoveDown => 'Move down';

  @override
  String get tavernGroupRemove => 'Remove from the group';

  @override
  String get tavernGroupAdd => 'Add a character';

  @override
  String get tavernGroupNoOthers => 'Everyone on the shelf is in it';

  @override
  String get tavernGroupUnavailable => 'Card missing';

  @override
  String tavernGroupSaveFailed(String reason) {
    return 'Couldn\'t save: $reason';
  }

  @override
  String get tavernGroupErrorNotGroup => 'This is no longer a group chat';

  @override
  String get tavernGroupErrorCharacterNotFound => 'That character\'s card is gone';

  @override
  String get tavernGroupErrorMemberExists => 'That character is already in the group';

  @override
  String get tavernGroupErrorMemberNotFound => 'That character is no longer in the group';

  @override
  String get tavernGroupErrorInvalidMembers => 'Members can\'t repeat, and a group needs at least one character';

  @override
  String get tavernGroupErrorInvalidTalkativeness => 'Talkativeness goes from 0 to 1';

  @override
  String get tavernGroupErrorInvalidLimit => 'At least one member speaks each round';

  @override
  String get tavernGroupErrorInvalidOrder => 'That order doesn\'t match the members; open it again and reorder';

  @override
  String get tavernGroupErrorHostInUse => 'This character hosts a group chat; delete that chat first';

  @override
  String get tavernGroupErrorInvalidTitle => 'A group chat\'s name can\'t be blank';

  @override
  String tavernToolRollUnsettled(String dice) {
    return '🎲 $dice: result not confirmed yet';
  }

  @override
  String tavernToolRollNotDone(String dice) {
    return '🎲 $dice: not rolled';
  }

  @override
  String tavernToolRollPass(int target) {
    return 'target $target, passed';
  }

  @override
  String tavernToolRollFail(int target) {
    return 'target $target, missed';
  }

  @override
  String tavernToolMemory(String text) {
    return 'Wants to remember: \"$text\"';
  }

  @override
  String get tavernToolMemoryAccept => 'Remember';

  @override
  String get tavernToolMemoryReject => 'No';

  @override
  String get tavernToolMemoryStaged => 'Decided once this turn is written';

  @override
  String tavernToolMemoryIneligible(String reason) {
    return 'Can\'t be decided now: $reason';
  }

  @override
  String get tavernToolMemoryAccepted => 'Remembered';

  @override
  String get tavernToolMemoryAuto => 'Remembered by the automatic setting';

  @override
  String get tavernToolMemoryRejected => 'Not remembered';

  @override
  String get tavernToolMemoryInactive => 'This turn didn\'t finish normally; not remembered';

  @override
  String get tavernToolMemoryWaiting => 'Your last decision hasn\'t gone through yet';

  @override
  String tavernToolMemoryNotApplied(String reason) {
    return 'Not remembered: $reason';
  }

  @override
  String tavernToolMemoryFailed(String detail) {
    return 'Didn\'t go through: $detail';
  }

  @override
  String get tavernToolReasonRevision => 'it has changed; refresh and decide again';

  @override
  String get tavernToolReasonResolved => 'already decided';

  @override
  String get tavernToolReasonContext => 'the chat has changed';

  @override
  String get tavernToolReasonDeleted => 'that reply was deleted';

  @override
  String get tavernToolReasonChanged => 'that reply was edited';

  @override
  String get tavernToolReasonBranch => 'not on the current branch';

  @override
  String get tavernToolReasonInactive => 'no longer active';

  @override
  String get tavernToolReasonUnknown => 'reason unknown';

  @override
  String get tavernToolPolicy => 'Tools';

  @override
  String get tavernToolPolicyRoll => 'Let characters roll dice';

  @override
  String get tavernToolPolicyRollSubtitle => 'When a reply needs a roll, the tavern rolls it and keeps the result';

  @override
  String get tavernToolPolicyRemember => 'Let characters keep notes';

  @override
  String get tavernToolPolicyRememberSubtitle =>
      'What a character finds worth remembering goes into memory, as set below';

  @override
  String get tavernToolPolicyMode => 'Keeping notes';

  @override
  String get tavernToolPolicyModeAsk => 'Ask me first';

  @override
  String get tavernToolPolicyModeAuto => 'Automatically';

  @override
  String get tavernToolPolicyDiagnostics =>
      'Part of this setting couldn\'t be read; the tool it belongs to is off for now';

  @override
  String get tavernToolPolicyNote =>
      'Active only on DeepSeek with thinking off. Takes effect next turn; cards can override.';

  @override
  String tavernToolPolicyFailed(String detail) {
    return 'Didn\'t change: $detail';
  }

  @override
  String get tavernChatTools => 'Tools in this chat';

  @override
  String get tavernChatToolFollow => 'As set';

  @override
  String get tavernChatToolOn => 'On';

  @override
  String get tavernChatToolOff => 'Off';

  @override
  String tavernChatToolNow(String roll, String remember) {
    return 'In this chat: dice $roll, memories $remember';
  }

  @override
  String get tavernChatToolHeld => 'What tavern settings turned off stays off, even if on here';

  @override
  String tavernInspectRequests(int count) {
    return '$count requests';
  }

  @override
  String tavernInspectUsageTotals(String prompt, String hit, String completion) {
    return 'In $prompt (cached $hit) · out $completion';
  }

  @override
  String get tavernReqUsagePrompt => 'In';

  @override
  String get tavernReqUsageCache => 'Cached';

  @override
  String get tavernReqUsageCompletion => 'Out';

  @override
  String tavernReqUsageLine(String field, String parts) {
    return '$field: $parts';
  }

  @override
  String get tavernReqUsageJoin => ', ';

  @override
  String tavernReqUsageKnown(String known) {
    return '$known known';
  }

  @override
  String tavernReqUsageUnknown(int count) {
    return '$count not known';
  }

  @override
  String tavernReqUsageMissing(int count) {
    return '$count not reported';
  }

  @override
  String tavernReqUsageInvalid(int count) {
    return '$count reported wrongly';
  }

  @override
  String get tavernToolFailBudget => 'Hit this turn’s tool limit and stopped; dice already rolled still count.';

  @override
  String get tavernToolFailBatch => 'The model asked for too many tools at once; that batch was not run';

  @override
  String get tavernToolFailProtocol => 'The model\'s tool call was malformed and was not run';

  @override
  String get tavernToolFailSnapshot => 'This model\'s reply can\'t continue with tools, so it stops here';

  @override
  String get tavernToolFailReceipt => 'A tool\'s result couldn\'t be saved; check this turn again shortly';

  @override
  String get tavernToolFailAnchor => 'The chat changed during this turn, so it did not go on';

  @override
  String get tavernToolFail => 'Something went wrong with a tool';

  @override
  String tavernToolFailDetail(String detail) {
    return 'Something went wrong with a tool: $detail';
  }

  @override
  String get tavernDiceUnsettled => 'The result is not confirmed yet; check again';

  @override
  String get tavernDicePending => 'Your last roll isn\'t confirmed yet';

  @override
  String get tavernDiceRecheck => 'Check again';

  @override
  String get tavernDiceForget => 'Let it go';

  @override
  String get tavernDiceBusy => 'Busy right now; roll once this turn is written';

  @override
  String get tavernDiceOff => 'Dice are turned off in tavern settings';

  @override
  String tavernDiceFailed(String detail) {
    return 'Didn\'t roll: $detail';
  }

  @override
  String tavernDiceNotSaved(String detail) {
    return 'Didn\'t go through: $detail';
  }

  @override
  String get tavernChannel => 'Channel';

  @override
  String get tavernChannelDeepSeek => 'DeepSeek';

  @override
  String get tavernChannelDeepSeekNote => 'Uses the app\'s DeepSeek key';

  @override
  String get tavernChannelAdd => 'Add a channel';

  @override
  String get tavernChannelEdit => 'Edit channel';

  @override
  String get tavernChannelsNote =>
      'Add any OpenAI-compatible endpoint (relays, OpenRouter, local models). Keys stay in secure storage on this phone. Cost estimates cover DeepSeek only; others show tokens.';

  @override
  String get tavernChannelName => 'Name';

  @override
  String get tavernChannelNameHint => 'Leave empty to use the address';

  @override
  String get tavernChannelBaseUrlInvalid => 'Starts with http:// or https://';

  @override
  String get tavernChannelKeyOptional => 'A local server without a key can leave this empty';

  @override
  String get tavernChannelKeyKept => 'A key is saved; leave empty to keep it';

  @override
  String get tavernChannelFetchModels => 'Fetch list';

  @override
  String get tavernChannelFetching => 'Fetching…';

  @override
  String tavernChannelFetchFailed(String detail) {
    return 'Couldn\'t get the model list ($detail). You can type the model name.';
  }

  @override
  String get tavernChannelNoModels => 'This service lists no models. Type the model name.';

  @override
  String get tavernChannelModelHint => 'The model name your provider gives';

  @override
  String get tavernChannelModelMissing => 'Enter a model name';

  @override
  String get tavernChannelPickModel => 'Pick a model';

  @override
  String get tavernChannelSearchModels => 'Search models';

  @override
  String get tavernChannelDeepSeekApi => 'Send as DeepSeek\'s API';

  @override
  String get tavernChannelDeepSeekApiNote =>
      'Enables DeepSeek continuation and Thinking—turn on only for DeepSeek or transparent relays.';

  @override
  String get tavernChannelDelete => 'Delete channel';

  @override
  String tavernChannelDeleteTitle(String name) {
    return 'Delete “$name”?';
  }

  @override
  String get tavernChannelDeleteMessage => 'Its key is deleted too. If it\'s in use, DeepSeek takes over.';

  @override
  String get tavernChannelCopyFromApp => 'Copy from the app\'s channels';

  @override
  String get tavernSetupDeepSeek => 'Add a DeepSeek API key';

  @override
  String get tavernSetupChannelNote => 'A third-party, relay or local model';

  @override
  String tavernChannelFromApp(String name) {
    return 'The tavern now uses “$name” from the app';
  }

  @override
  String get tavernModelName => 'Model name';

  @override
  String get tavernNumberCustom => 'Custom';

  @override
  String get tavernNumberType => 'Enter a number';

  @override
  String tavernNumberRange(String min, String max) {
    return 'Enter a number from $min to $max';
  }

  @override
  String tavernNumberRangeWhole(String min, String max) {
    return 'Enter a whole number from $min to $max';
  }

  @override
  String get tavernTopP => 'Top P';

  @override
  String get tavernPresencePenalty => 'Presence penalty';

  @override
  String get tavernFrequencyPenalty => 'Frequency penalty';

  @override
  String get tavernPresetSampling => 'Sampling';

  @override
  String get tavernChannelHeaders => 'Request headers (optional)';

  @override
  String get tavernChannelHeadersNote =>
      'One per line, as “Name: value”. Kept in this phone\'s secure storage, like the key.';

  @override
  String get tavernChannelHeadersInvalid => 'Write each line as “Name: value”';

  @override
  String get tavernAuxiliary => 'Helper model';

  @override
  String get tavernAuxiliaryNote => 'Used for the director, picking who speaks in a group, and secrets';

  @override
  String get tavernAuxiliaryAuto => 'Automatic';

  @override
  String get tavernAuxiliaryAutoNote => 'Follows the main channel: Flash on DeepSeek, the same model elsewhere';

  @override
  String get tavernAuxiliaryDeepSeek => 'DeepSeek Flash';

  @override
  String get tavernChannelKeyClear => 'Clear';

  @override
  String get tavernChannelKeyCleared => 'The key is cleared when you save';

  @override
  String get tavernDrafts => 'Drafts';

  @override
  String get tavernDraftsSubtitle => 'Changes wait in a draft until you pick what goes into the real one';

  @override
  String get tavernDraftsForCard => 'Change this card with AI';

  @override
  String get tavernDraftsEmpty => 'No drafts yet';

  @override
  String get tavernDraftsEmptyOwn => 'Start a draft and tell the AI how to change this card.';

  @override
  String get tavernDraftsEmptyAll =>
      'Start one from a character\'s page, or from a file: it stays a draft, nothing is imported.';

  @override
  String get tavernDraftNew => 'New draft';

  @override
  String get tavernDraftFromFile => 'Draft from a file';

  @override
  String tavernDraftSeedUnsupported(String name) {
    return '$name isn\'t a card or a lorebook';
  }

  @override
  String get tavernDraft => 'Draft';

  @override
  String get tavernDraftSubtitle => 'Nothing here is in the real one yet';

  @override
  String get tavernDraftGone => 'This draft is gone';

  @override
  String get tavernDraftKindCharacter => 'Card';

  @override
  String get tavernDraftKindPreset => 'Preset';

  @override
  String tavernDraftNewSource(String name) {
    return '$name (not saved yet)';
  }

  @override
  String get tavernDraftGreetings => 'Other greetings';

  @override
  String tavernDraftEntry(int n) {
    return 'Entry $n';
  }

  @override
  String get tavernDraftNoChanges => 'No changes yet';

  @override
  String get tavernDraftNoChangesHint => 'Tell the AI below what to change';

  @override
  String get tavernDraftBefore => 'Was';

  @override
  String get tavernDraftAfter => 'Becomes';

  @override
  String get tavernDraftAbsent => '(none)';

  @override
  String get tavernDraftRemoved => 'Removed';

  @override
  String get tavernDraftAppliedChange => 'Applied';

  @override
  String tavernDraftDependsOn(int n) {
    return 'Goes with $n earlier change(s)';
  }

  @override
  String get tavernDraftRemoveChange => 'Take this out of the draft';

  @override
  String tavernDraftApply(int n) {
    return 'Apply $n';
  }

  @override
  String get tavernDraftSaveNew => 'Save as new';

  @override
  String get tavernDraftSavedNew => 'Saved as new';

  @override
  String get tavernDraftChecked => 'Checked: nothing found';

  @override
  String get tavernDraftCannotApply => 'Regex and preset drafts can be previewed, not applied yet';

  @override
  String tavernDraftApplied(String name) {
    return 'Applied to $name';
  }

  @override
  String get tavernDraftNoChange => 'Same as now: nothing to change';

  @override
  String tavernDraftNotApplied(String reason) {
    return 'Not applied: $reason';
  }

  @override
  String get tavernDraftUnconfirmed =>
      'The write isn\'t confirmed yet. Don\'t repeat it; check the history in a while.';

  @override
  String tavernDraftApplyUnknown(String reason) {
    return 'No answer ($reason); tapping again continues the same one';
  }

  @override
  String tavernDraftBehind(String name) {
    return '“$name” changed since this draft started. Continue on the latest version and review your edits.';
  }

  @override
  String get tavernDraftCatchUp => 'Continue from now';

  @override
  String get tavernDraftChangedMeanwhile => 'The draft just changed; reloaded';

  @override
  String get tavernDraftPending => 'The last write isn\'t confirmed; it can\'t be applied again yet';

  @override
  String get tavernDraftDelete => 'Delete draft';

  @override
  String get tavernDraftDeleteTitle => 'Delete this draft?';

  @override
  String get tavernDraftDeleteBody => 'Only the draft goes; what was applied stays.';

  @override
  String get tavernDraftAskHint => 'What to change? e.g. a cooler greeting';

  @override
  String get tavernDraftAiSend => 'Ask the AI';

  @override
  String get tavernDraftAiStop => 'Stop';

  @override
  String get tavernDraftAiTitle => 'AI';

  @override
  String get tavernDraftAiRunning => 'Working…';

  @override
  String get tavernDraftAiDone => 'Done: the changes are above; pick and apply';

  @override
  String get tavernDraftAiStopped => 'Stopped';

  @override
  String get tavernDraftAiConflict => 'The draft changed meanwhile; the AI stopped';

  @override
  String get tavernDraftAiBudget => 'Four requests used; it stopped here';

  @override
  String get tavernDraftAiFailed => 'Something went wrong';

  @override
  String get tavernDraftAiInterrupted => 'Interrupted (the app closed)';

  @override
  String get tavernDraftEarlier => 'Asked before';

  @override
  String tavernDraftRunReceipts(int changes, int requests) {
    return '$changes edit(s) · $requests request(s)';
  }

  @override
  String get tavernDraftHistory => 'Versions';

  @override
  String get tavernDraftHistoryEmpty => 'No versions recorded yet';

  @override
  String get tavernDraftHistoryNote =>
      'Restoring saves as a new version; newer versions, images, and chats stay intact.';

  @override
  String tavernDraftVersion(int n) {
    return 'Version $n';
  }

  @override
  String get tavernDraftVersionCurrent => 'Current';

  @override
  String get tavernDraftRestore => 'Go back to it';

  @override
  String tavernDraftRestoreTitle(int n) {
    return 'Go back to version $n?';
  }

  @override
  String get tavernDraftRestoreBody => 'It is saved as a new version.';

  @override
  String tavernDraftRestored(int n) {
    return 'Back to version $n';
  }

  @override
  String get tavernDraftRestoreMoved => 'It changed meanwhile; try again';

  @override
  String get tavernDraftPrompt => 'Prompt with the draft';

  @override
  String get tavernDraftPromptSubtitle => 'What the next turn would send with the ticked changes; nothing is sent';

  @override
  String get tavernDraftPromptFrom => 'After which chat';

  @override
  String get tavernDraftPromptFirst => 'A new chat';

  @override
  String get tavernDraftPromptText => 'Next line (optional)';

  @override
  String get tavernDraftPromptTextHint => 'What you would say';

  @override
  String get tavernDraftPromptShow => 'Show the prompt';

  @override
  String get tavernDraftPromptComplete => 'Prompt';

  @override
  String get tavernDraftPromptUnsupported => 'Part of this card can\'t be put together faithfully in a preview';

  @override
  String get tavernDraftPromptNote => 'The card\'s scripts don\'t run in a preview.';

  @override
  String tavernDraftUsagePartial(String prompt, String completion) {
    return 'Reported: in $prompt · out $completion (some requests reported nothing)';
  }

  @override
  String get tavernDraftTrial => 'Try it';

  @override
  String get tavernDraftTrialSubtitle => 'A few lines with the draft in a chat of its own; real chats aren\'t touched';

  @override
  String get tavernDraftTrialNote => 'The model is really asked and billed as used; four lines at most.';

  @override
  String tavernDraftTrialLine(int n) {
    return 'Line $n';
  }

  @override
  String get tavernDraftTrialMore => 'Add a line';

  @override
  String get tavernDraftTrialPlay => 'Start';

  @override
  String get tavernDraftTrialRunning => 'Playing…';

  @override
  String get tavernDraftTrialDone => 'Done';

  @override
  String get tavernDraftTrialUnsupported => 'This draft can\'t be tried yet';

  @override
  String get tavernImportFromDeepSeek => 'Bring over from DeepSeek';

  @override
  String get tavernImportFromDeepSeekSubtitle => 'Pick the ZIP exported in DeepSeek\'s settings';

  @override
  String get tavernDeepSeekTitle => 'Bring chats over from DeepSeek';

  @override
  String tavernDeepSeekFound(int count) {
    return '$count chats found. Tick the ones to continue.';
  }

  @override
  String tavernDeepSeekMessages(int count) {
    return '$count messages';
  }

  @override
  String get tavernDeepSeekUntitled => 'Untitled chat';

  @override
  String get tavernDeepSeekAlready => 'Already here; tap to open';

  @override
  String tavernDeepSeekMore(int count) {
    return 'Show more ($count left)';
  }

  @override
  String tavernDeepSeekTake(int count) {
    return 'Bring over ($count)';
  }

  @override
  String get tavernDeepSeekTaking => 'Bringing over…';

  @override
  String get tavernDeepSeekNotExport => 'This isn\'t a DeepSeek chat export';

  @override
  String get tavernDeepSeekNotExportMessage => 'Pick the ZIP DeepSeek gives you when you export all chats';

  @override
  String get tavernDeepSeekFailed => 'Couldn\'t bring it over; try again';

  @override
  String tavernDeepSeekTaken(int count) {
    return '$count chats brought over; the rest are in the chat list';
  }

  @override
  String get tavernIslandStoryWaiting => 'Loading this message’s data…';

  @override
  String tavernIslandStoryFailed(String reason) {
    return 'Could not read this message’s data: $reason';
  }

  @override
  String get tavernPacks => 'Gameplay packs';

  @override
  String get tavernPacksSubtitle => 'A pack takes effect once added globally, to a character or to a chat.';

  @override
  String get tavernPacksEmpty => 'No gameplay packs yet';

  @override
  String get tavernPacksEmptyNote =>
      'Import a .dshpack file. Importing only saves it—nothing activates or creates characters automatically.';

  @override
  String get tavernPackImport => 'Import pack';

  @override
  String tavernPackInstalled(String title, String version) {
    return 'Imported $title $version';
  }

  @override
  String tavernPackAlreadyInstalled(String title, String version) {
    return '$title $version is already installed with the same content';
  }

  @override
  String tavernPackVersionCount(int n) {
    return '$n versions';
  }

  @override
  String tavernPackWithdrawnShort(String version) {
    return '$version (withdrawn)';
  }

  @override
  String get tavernPackWithdrawnLabel => 'Withdrawn';

  @override
  String get tavernPackShowWithdrawn => 'Show withdrawn versions';

  @override
  String get tavernPackScopeGlobal => 'On everywhere';

  @override
  String get tavernPackScopeCharacter => 'This character\'s packs';

  @override
  String get tavernPackScopeChat => 'This chat\'s packs';

  @override
  String get tavernPackForCardSubtitle => 'Used by every chat with this card';

  @override
  String get tavernPackBindingsSubtitle => 'Changes take effect when saved; preview to see what they compose into';

  @override
  String get tavernPackOrderNote =>
      'Applied top to bottom—preview shows which pack wins conflicts. Tap a row to switch versions, reorder, or bind.';

  @override
  String get tavernPackAdd => 'Add a pack';

  @override
  String get tavernPackUnsaved => 'Not saved';

  @override
  String get tavernPackResetPending => 'Once-only state resets on save';

  @override
  String tavernPackCastMappedCount(int n) {
    return '$n characters linked';
  }

  @override
  String get tavernPackRemovedBindings => 'Removed';

  @override
  String get tavernPackPickVersion => 'Change version';

  @override
  String get tavernPackMoveUp => 'Move up';

  @override
  String get tavernPackMoveDown => 'Move down';

  @override
  String get tavernPackResetOnce => 'Reset once-only state';

  @override
  String get tavernPackRestore => 'Restore';

  @override
  String get tavernPackRemoveBinding => 'Remove';

  @override
  String get tavernPackSaved => 'Saved';

  @override
  String tavernPackUnanswered(String reason) {
    return 'No answer: $reason. Saving again retries the same operation';
  }

  @override
  String get tavernPackVersion => 'Version';

  @override
  String get tavernPackAddGlobal => 'Turn on everywhere';

  @override
  String get tavernPackAddNote => 'For one character or chat: add it on the character page or the stage panel';

  @override
  String get tavernPackCast => 'Characters';

  @override
  String get tavernPackCastNote => 'Importing makes a new character; the original card is untouched.';

  @override
  String get tavernPackCastFromCard => 'Full character card';

  @override
  String get tavernPackCastImportAction => 'Import as character';

  @override
  String tavernPackCastImportTitle(String name) {
    return 'Import $name as a new character?';
  }

  @override
  String get tavernPackCastImportNote =>
      'Creates a new character in your library; switching pack versions later won’t overwrite it.';

  @override
  String tavernPackCastImported(String name) {
    return 'Imported $name';
  }

  @override
  String get tavernPackCastNotAdopted => 'No character was made this time';

  @override
  String tavernPackCastUnknown(String state) {
    return 'Not confirmed yet ($state); check the library in a moment';
  }

  @override
  String get tavernPackCastMapping => 'Linked characters';

  @override
  String get tavernPackCastMapped => 'Linked';

  @override
  String get tavernPackResources => 'Resources';

  @override
  String tavernPackIssueCount(int n) {
    return '$n notes';
  }

  @override
  String get tavernPackDeclaration => 'Declaration check';

  @override
  String get tavernPackDeclarationNote =>
      'Import check: installed blocks may not all run; conditional and opaque parts depend on runtime context.';

  @override
  String get tavernPackNothingNoted => 'Nothing to note';

  @override
  String get tavernPackExportOriginal => 'Export the original file';

  @override
  String get tavernPackWithdraw => 'Withdraw this version';

  @override
  String tavernPackWithdrawTitle(String version) {
    return 'Withdraw $version?';
  }

  @override
  String get tavernPackWithdrawNote =>
      'Blocks new picks of this version without breaking existing bindings; files and history stay exportable.';

  @override
  String get tavernPackPreview => 'Preview';

  @override
  String get tavernPackPreviewSubtitle => 'Composed with the current changes; nothing is saved or run';

  @override
  String get tavernPackPreviewSources => 'Sources';

  @override
  String get tavernPackPreviewDefinitions => 'Definitions';

  @override
  String get tavernPackPreviewConflicts => 'Conflicts';

  @override
  String get tavernPackPreviewFields => 'Field sources';

  @override
  String get tavernPackPreviewState => 'Current value';

  @override
  String get tavernPackPreviewNote => 'Read only: no binding is saved, no variable set up, no model asked.';

  @override
  String get tavernPackStateUnavailable => 'This chat has no state to check yet';

  @override
  String get tavernPackStateNotValidated =>
      'The current value wasn\'t validated this time; see the definitions and conflicts';

  @override
  String get tavernPackStateValid => 'The current value fits the composed definition';

  @override
  String get tavernPackStateInvalid => 'The current value doesn\'t fit the composed definition';

  @override
  String get tavernPackStateMissing => 'This chat has no such value';

  @override
  String get tavernPackCardExport => 'Export with packs';

  @override
  String get tavernPackCardExportMenuSubtitle => 'Fold chosen pack resources into the card';

  @override
  String get tavernPackCardExportSubtitle => 'Preview first; export once nothing blocks it';

  @override
  String get tavernPackExportFormat => 'Format';

  @override
  String get tavernPackExportCopyMedia => 'Include the card\'s images';

  @override
  String get tavernPackExportFlattenNote =>
      'Flattening into one card may slightly change scope, order, budget, and timing.';

  @override
  String get tavernPackExportNoResources => 'The packs on for this card have no resources a card can carry';

  @override
  String get tavernPackExportFindings => 'Preview';

  @override
  String tavernPackExportMappings(int ids, int resources) {
    return '$ids identities and $resources resources rewritten';
  }

  @override
  String get tavernPackExportGo => 'Export';

  @override
  String get tavernPackExportPreviewFirst => 'Preview first';

  @override
  String get tavernPackExportBlocked => 'Something blocks the export';

  @override
  String get tavernPackDraftExport => 'Export as pack';

  @override
  String tavernPackDraftExportSubtitle(int n) {
    return 'A new .dshpack from this draft\'s character definition and all $n changes';
  }

  @override
  String get tavernPackDraftId => 'Pack ID';

  @override
  String get tavernPackDraftRoots => 'State paths to include';

  @override
  String get tavernPackDraftRootsHint => 'e.g. /hp /items; empty for all of it';

  @override
  String get tavernPackInstallMade => 'Install here';

  @override
  String get tavernPackCommitted => 'The change took effect, but a later notice failed';

  @override
  String get tavernPackVersionConflict =>
      'This pack ID and version already exist with different content; use a new version name';

  @override
  String get tavernPackRevisionConflict => 'Changed elsewhere. Refreshed: please make this change again';

  @override
  String get tavernPackOperationConflict => 'This operation\'s ID was already used; please do it again';

  @override
  String get tavernPackVersionNotFound => 'Version not found';

  @override
  String get tavernPackVersionRemoved => 'This version is withdrawn and can\'t be chosen anew';

  @override
  String get tavernPackTimerConflict =>
      'Upgrade changed sticky/cooldown settings: reset once-only state or add a new instance.';

  @override
  String get tavernPackTargetGone => 'The character, chat or binding is gone';

  @override
  String get tavernPackAuthorityConflict => 'The character\'s source changed; refresh and confirm again';

  @override
  String get tavernPackCastUnproven => 'Can\'t confirm this character was imported from this pack';

  @override
  String get tavernPackCastOtherVersion => 'The linked character comes from another version of this pack';

  @override
  String get tavernPackExportChanged => 'The export\'s sources or options changed; preview again';

  @override
  String get tavernScripts => 'Script library';

  @override
  String get tavernScriptsEmpty => 'No global scripts yet';

  @override
  String get tavernScriptsEmptyMessage =>
      'Import a script JSON from Tavern Helper; the ones turned on run on the whole-page canvas.';

  @override
  String get tavernScriptsImport => 'Import scripts';

  @override
  String tavernScriptsImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Added $count scripts to the library',
      one: 'Added a script to the library',
    );
    return '$_temp0';
  }

  @override
  String get tavernScriptsExportAll => 'Export all';

  @override
  String get tavernScriptsOrder => 'Reorder';

  @override
  String get tavernScriptsOrderNote => 'They run top to bottom. Drag the handle on the right to move one.';

  @override
  String tavernScriptCount(int count) {
    return '$count';
  }

  @override
  String get tavernScriptUnnamed => 'Untitled script';

  @override
  String get tavernScriptOpenFolder => 'Open folder';

  @override
  String get tavernScriptExport => 'Export';

  @override
  String get tavernScriptDelete => 'Delete';

  @override
  String tavernScriptDeleteTitle(String name) {
    return 'Delete $name?';
  }

  @override
  String get tavernScriptDeleteMessage => 'Its variables and buttons go with it. It can\'t be brought back.';

  @override
  String get tavernChatScripts => 'Scripts';

  @override
  String get tavernChatScriptsNote => 'In the order they run';

  @override
  String get tavernScriptSourceGlobal => 'Global';

  @override
  String get tavernScriptSourcePreset => 'Preset';

  @override
  String get tavernScriptSourceCard => 'Card';

  @override
  String tavernChatScriptsSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count scripts didn\'t run',
      one: 'A script didn\'t run',
    );
    return '$_temp0';
  }

  @override
  String get updateCheck => 'Check for updates';

  @override
  String get updateAutoCheck => 'Check automatically';

  @override
  String get updateAutoCheckDaily => 'Once a day';

  @override
  String get updateTileDownloading => 'Downloading';

  @override
  String updateTileDownloadingPercent(int percent) {
    return 'Downloading $percent%';
  }

  @override
  String get updateTileVerifying => 'Verifying';

  @override
  String get updateTileReady => 'Ready to install';

  @override
  String get updateTileInstalling => 'Installing';

  @override
  String updateTileSkipped(String version) {
    return 'Skipped $version';
  }

  @override
  String updateTileNewVersion(String version) {
    return 'New: $version';
  }

  @override
  String get updateTileUpToDate => 'Up to date';

  @override
  String get updateTileUnavailable => 'Can’t check right now';

  @override
  String get updateUpToDate => 'You’re up to date';

  @override
  String get updateCheckUnavailable => 'Can’t check for updates right now. Try again later.';

  @override
  String get updateDownloadInterrupted => 'Download interrupted';

  @override
  String get updateDownloadInterruptedMessage => 'The network is disconnected or too slow. Retry to resume.';

  @override
  String get updateDownloadUnavailable => 'Download link unavailable';

  @override
  String get updateDownloadUnavailableMessage => 'Try again later, or download from the release page.';

  @override
  String get updateChecksumFailed => 'Package verification failed';

  @override
  String get updateChecksumFailedMessage => 'The file doesn’t match the release and was deleted. Try again.';

  @override
  String get updateChecksumMissing => 'Verification info missing';

  @override
  String get updateChecksumMissingMessage => 'For safety, download from the release page to install.';

  @override
  String get updateStorageWriteFailed => 'Couldn’t save package';

  @override
  String get updateStorageWriteFailedMessage => 'Storage may be full. Free up space and try again.';

  @override
  String get updateFreeSpaceRetry => 'Free up space and try again.';

  @override
  String updateSpaceRequired(String size) {
    return 'About $size of free space needed. Free up space and try again.';
  }

  @override
  String get updateSettingsOpenFailed => 'Couldn’t open system settings';

  @override
  String get updateSettingsOpenFailedMessage =>
      'Allow “Install unknown apps” in Settings → Apps → DSH Go, then return to install.';

  @override
  String get updateInstallCancelled => 'Installation cancelled';

  @override
  String get updateInstallCancelledMessage => 'The package is saved. You can install it anytime.';

  @override
  String get updateInstallUnconfirmed => 'Installation result not confirmed';

  @override
  String get updateInstallUnconfirmedMessage =>
      'The package is saved. Check any system prompts, then retry or open it with the system installer.';

  @override
  String get updateSignatureMismatch => 'App signatures don’t match';

  @override
  String get updateSignatureMismatchMessage =>
      'The installed version has a different signature (likely a test build), so uninstall it before installing this update.\n\nNote: uninstalling erases chats, Linux, and settings.';

  @override
  String get updateWrongPackage => 'This isn’t a DSH package';

  @override
  String get updateWrongPackageMessage => 'The wrong file was downloaded and deleted. Try again later.';

  @override
  String get updateDowngradeBlocked => 'Can’t install an older version';

  @override
  String get updateDowngradeBlockedMessage => 'The DSH on your phone is newer than this package.';

  @override
  String get updateIncompatible => 'Incompatible with this phone';

  @override
  String get updateIncompatibleMessage =>
      'The package’s required Android version or processor architecture doesn’t match your phone.';

  @override
  String get updatePackageCorrupt => 'Package is damaged';

  @override
  String get updatePackageCorruptMessage => 'It was deleted. Download it again.';

  @override
  String get updateInstallBlocked => 'Installation blocked';

  @override
  String get updateInstallBlockedMessage =>
      'Allow installation in the system prompt. If blocked outright (e.g., Xiaomi), try Shizuku or on-device ADB under “Installation route”—no re-signing needed.';

  @override
  String get updateInstallIncomplete => 'Installation incomplete';

  @override
  String get updateInstallIncompleteMessage => 'Try again, or download from the release page.';

  @override
  String updateBrowserOpenFailed(String host, String path) {
    return 'Couldn’t open your browser. Visit $host$path manually.';
  }

  @override
  String updateUpToDateVersion(String version) {
    return 'You’re up to date: $version';
  }

  @override
  String updateCurrentVersion(String version) {
    return 'Current $version';
  }

  @override
  String get updateNewVersionFound => 'New version available';

  @override
  String get updateReleaseNotes => 'What’s new';

  @override
  String get updateNoReleaseNotes => 'No release notes for this version.';

  @override
  String get updateInstallKeepsData => 'DSH Go closes to install. Your chats and settings stay.';

  @override
  String get updateNoCompatiblePackage => 'No package for this phone';

  @override
  String get updateDownloading => 'Downloading';

  @override
  String updateDownloadSource(String source) {
    return 'Via $source';
  }

  @override
  String get updateDownloadInBackgroundNote => 'Download continues after you close this window';

  @override
  String get updateVerifyingPackage => 'Verifying package…';

  @override
  String get updateVerifyingPackageNote => 'Checking the file matches the release';

  @override
  String get updateInstalling => 'Installing…';

  @override
  String get updateConfirmInstallNote => 'Confirm installation in the system prompt';

  @override
  String get updatePackageDownloaded => 'Package downloaded';

  @override
  String get updateReadyToInstall => 'Verified and ready to install.';

  @override
  String get updateAllowInstall => 'Allow DSH Go to install apps';

  @override
  String get updateAllowInstallMessage =>
      'Turn on “Install unknown apps” in system settings. Installation resumes when you return.';

  @override
  String get updateOpenReleasePage => 'Open release page';

  @override
  String get updateUpdateNow => 'Update now';

  @override
  String get updateSkipVersion => 'Skip this version';

  @override
  String get updateInstallWithSystem => 'Install with the system installer';

  @override
  String get updateSystemInstallerFailed => 'Couldn\'t open the system installer';

  @override
  String get updateExportApk => 'Save the package';

  @override
  String get updateExportApkTitle => 'Save the package?';

  @override
  String get updateExportApkMessage =>
      'Copies the verified package to Downloads/DSH-Go so you can re-sign and install it (e.g., with MT Manager).\n\nNote: self-signed builds won\'t match our official signature, so future in-app updates will always fail with a signature mismatch and need manual re-signing.\n\nIf the system just blocks installs (e.g., Xiaomi), try Shizuku or on-device ADB under “Installation route” first—no re-signing needed.';

  @override
  String updateExportApkDone(String path) {
    return 'Saved to Downloads/$path';
  }

  @override
  String get updateExportApkFailed => 'Couldn\'t save the package';

  @override
  String get updateStarProject => 'Star it';

  @override
  String get updateCancelDownload => 'Cancel download';

  @override
  String get updateDownloadInBackground => 'Download in background';

  @override
  String get updateVerifying => 'Verifying…';

  @override
  String get updateInstallingBusy => 'Installing…';

  @override
  String get updateOpenPermissionSettings => 'Turn on';

  @override
  String updateNoAbiPackage(String abi) {
    return 'No $abi package for this release yet. Check the release page.';
  }

  @override
  String get updateNoPackage => 'No package for this release yet. Check the release page.';

  @override
  String updateDownloadingPercent(int percent) {
    return 'Downloading $percent%';
  }

  @override
  String get usageStatsTitle => 'Send anonymous usage stats';

  @override
  String get usageStatsSection => 'Improve DSH Go';

  @override
  String get usageStatsFooter =>
      'Covers only dsh-go feature counts, token usage, and device/version info—no chats, cards, files, or accounts. Does not control Google ML Kit SDK.';

  @override
  String get usageNoticeBody => 'No chats or personal info.\nTurn off anytime.';

  @override
  String get usageUpgradeNotice => 'New: anonymous usage stats to help improve DSH Go.\nNo chats or personal info.';

  @override
  String get usageV4Welcome => 'Daily feature and token summaries. No chats. Turn off anytime.';

  @override
  String get usageV4Notice => 'Daily summaries of feature usage, token counts, and crashes. No chats.';

  @override
  String get usageUpgradeLearn => 'Learn more';

  @override
  String get usageUpgradeOff => 'Turn off';

  @override
  String get usageStatsAndroidFooter =>
      'Sends anonymous feature stats (no chats, files, or accounts). When off, Android collects daily active counts only.';

  @override
  String viewArtifactSaved(String value) {
    return 'Saved to $value';
  }

  @override
  String get viewDownloadFolder => 'Downloads/';

  @override
  String get viewArtifactNoPreview => 'Can’t preview';

  @override
  String get viewArtifactNotText => 'Not a text file';

  @override
  String get viewArtifactLarge => 'Large file';

  @override
  String get viewArtifactMissing => 'This file is no longer available';

  @override
  String get viewArtifactNotFile => 'This isn’t a file';

  @override
  String get viewArtifactOpenFailed => 'Couldn’t open';

  @override
  String get viewArtifactMore => 'More actions';

  @override
  String get viewWorkspace => 'Workspace';

  @override
  String get viewArtifactEmpty => 'Empty file';

  @override
  String viewArtifactLines(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count lines', one: '1 line');
    return 'Large file. Showing the first $_temp0';
  }

  @override
  String viewArtifactRows(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count rows', one: '1 row');
    return 'Showing the first $_temp0';
  }

  @override
  String get viewArtifactColumns => 'Showing the first 200 columns';

  @override
  String viewArtifactWorksheet(int value) {
    return 'Sheet $value';
  }

  @override
  String get viewArtifactEmptySheet => 'Empty sheet';

  @override
  String get viewArtifactEmptyTable => 'Empty table';

  @override
  String get viewArtifactConvertFailed => 'Couldn’t convert';

  @override
  String get viewArtifactConverting => 'Converting to PDF…';

  @override
  String get viewArtifactImageFailed => 'Can’t display this image';

  @override
  String get viewArtifactPhoneOpen => 'Open in an app on this phone';

  @override
  String get viewArtifactPdfFailed => 'Can’t open this PDF. Try another app.';

  @override
  String viewArtifactPages(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count pages', one: '1 page');
    return '$_temp0';
  }

  @override
  String viewArtifactPage(int value) {
    return 'Page $value';
  }

  @override
  String get viewBalanceInvalidKey => 'Invalid key. Can’t check balance.';

  @override
  String get viewBalancePrefix => 'Balance ';

  @override
  String get viewBalanceLowSuffix => ' · Low balance';

  @override
  String get viewBalanceUnavailableSuffix => ' · Calls unavailable';

  @override
  String get viewBalanceTopUp => 'Top up';

  @override
  String get viewBalanceTitle => 'DeepSeek balance';

  @override
  String get viewBalanceKeyRequired => 'Enter an API key to check your balance';

  @override
  String get viewBalanceKeyInvalid => 'Invalid API key. Can’t check balance.';

  @override
  String viewBalancePaid(String value) {
    return 'Paid $value';
  }

  @override
  String viewBalanceGranted(String value) {
    return 'Bonus $value';
  }

  @override
  String get viewBalanceLow => 'Low balance';

  @override
  String get viewBalanceUnavailable => 'Calls unavailable';

  @override
  String get viewBalanceChecking => 'Checking balance…';

  @override
  String get viewBalanceCheckFailed => 'Can’t check balance right now';

  @override
  String get viewBalanceNoAlert => 'Off';

  @override
  String get viewBalanceBannerHidden => 'Balance alert hidden until next launch';

  @override
  String get viewBalanceTurnOff => 'Turn off';

  @override
  String viewBalanceBelow(String value) {
    return 'Below $value';
  }

  @override
  String get viewBalanceAlert => 'Low balance alert';

  @override
  String get viewBalanceThreshold => 'Alert threshold';

  @override
  String get viewBalanceGoTopUp => 'Top up';

  @override
  String viewBalanceRemaining(String value) {
    return 'Only $value left';
  }

  @override
  String get viewBalanceModelDisabled => 'Insufficient balance. Model disabled.';

  @override
  String get viewBalanceRestore => 'Top up to resume';

  @override
  String get viewUiIncomplete => 'View is still generating';

  @override
  String get viewUiInvalid => 'This view has a formatting error';

  @override
  String get viewUiResend => 'Ask to resend';

  @override
  String viewChartUnit(String value) {
    return 'Unit: $value';
  }

  @override
  String viewChartSeries(int value) {
    return 'Series $value';
  }

  @override
  String get viewChartTotal => 'Total';

  @override
  String get viewChartBar => 'Bar chart';

  @override
  String get viewChartHorizontalBar => 'Horizontal bar chart';

  @override
  String get viewChartLine => 'Line chart';

  @override
  String get viewChartDonut => 'Donut chart';

  @override
  String viewUiResendMessage(Object value) {
    return 'The previous dsh-ui view couldn’t be displayed: $value. Fix it and resend.';
  }

  @override
  String viewUiBytesLimit(int first, int second) {
    String _temp0 = intl.Intl.pluralLogic(first, locale: localeName, other: '$first bytes', one: '1 byte');
    String _temp1 = intl.Intl.pluralLogic(second, locale: localeName, other: '$second bytes', one: '1 byte');
    return 'View is $_temp0, exceeding the limit of $_temp1';
  }

  @override
  String get viewUiEmptyCode => 'Code block is empty';

  @override
  String viewUiInvalidJson(String message) {
    return 'Invalid JSON ($message)';
  }

  @override
  String get viewUiJsonRepaired => 'Comments or trailing commas ignored';

  @override
  String get viewUiExpectedObject => 'Expected a component object';

  @override
  String viewUiDepthLimit(int first, int second) {
    return 'Depth $first exceeds the limit of $second';
  }

  @override
  String get viewUiMissingType => 'Missing type';

  @override
  String viewUiUnknownComponent(String value) {
    return 'Unknown component $value';
  }

  @override
  String viewUiAvailableTypes(String first, String second) {
    return '$first; available: $second';
  }

  @override
  String viewUiExpectedChildren(int limit) {
    return 'Expected an array of 1 to $limit components';
  }

  @override
  String viewUiHiddenItems(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count more items hidden',
      one: '1 more item hidden',
    );
    return 'Truncated: $_temp0';
  }

  @override
  String viewUiNodeLimit(int first, int second) {
    String _temp0 = intl.Intl.pluralLogic(first, locale: localeName, other: '$first components', one: '1 component');
    String _temp1 = intl.Intl.pluralLogic(
      second,
      locale: localeName,
      other: '$second items truncated',
      one: '1 item truncated',
    );
    return 'Exceeded $_temp0; last $_temp1';
  }

  @override
  String viewUiChildLimit(int first, int second) {
    String _temp0 = intl.Intl.pluralLogic(first, locale: localeName, other: '$first items', one: '1 item');
    String _temp1 = intl.Intl.pluralLogic(
      second,
      locale: localeName,
      other: '$second items truncated',
      one: '1 item truncated',
    );
    return 'Exceeded $_temp0; last $_temp1';
  }

  @override
  String get viewUiExpectedString => 'Expected a string';

  @override
  String viewUiTextLimit(int first, int second) {
    String _temp0 = intl.Intl.pluralLogic(first, locale: localeName, other: '$first characters', one: '1 character');
    return '$_temp0, exceeding the limit of $second';
  }

  @override
  String get viewUiTextTruncated => 'Truncated: text too long';

  @override
  String get viewUiExpectedFinite => 'Expected a finite number';

  @override
  String get viewUiYes => 'Yes';

  @override
  String get viewUiNo => 'No';

  @override
  String get viewUiExpectedStringNumber => 'Expected a string or number';

  @override
  String viewUiUnknownTone(String value) {
    return 'Unknown tone $value, ignored; available: good, warn, bad';
  }

  @override
  String viewUiUnknownChart(String value) {
    return 'Unknown chart $value, drawn as bars; available: bar, hbar, line, donut';
  }

  @override
  String get viewUiExpectedCategories => 'Expected a non-empty array of labels';

  @override
  String viewUiCategoryLimit(int first, int second) {
    String _temp0 = intl.Intl.pluralLogic(first, locale: localeName, other: '$first categories', one: '1 category');
    return '$_temp0, exceeding the limit of $second';
  }

  @override
  String viewUiFirstPoints(int limit) {
    String _temp0 = intl.Intl.pluralLogic(limit, locale: localeName, other: '$limit points', one: '1 point');
    return 'Showing only the first $_temp0';
  }

  @override
  String viewUiExpectedSeries(String shape) {
    return 'Expected a non-empty array of $shape objects';
  }

  @override
  String get viewUiSkippedSeries => 'Expected an array of numbers; series skipped';

  @override
  String viewUiValuesCategories(int first, int second) {
    String _temp0 = intl.Intl.pluralLogic(first, locale: localeName, other: '$first values', one: '1 value');
    String _temp1 = intl.Intl.pluralLogic(second, locale: localeName, other: '$second categories', one: '1 category');
    return '$_temp0 for $_temp1; extra values dropped, missing values left blank';
  }

  @override
  String viewUiNonFiniteValues(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count non-finite values',
      one: '1 non-finite value',
    );
    return '$_temp0 left blank';
  }

  @override
  String get viewUiNoSeries => 'No series to draw';

  @override
  String viewUiDonutSeries(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count other series ignored',
      one: '1 other series ignored',
    );
    return 'Donut chart uses one series; $_temp0';
  }

  @override
  String get viewUiFirstSeries => 'Drawing only the first series';

  @override
  String viewUiSeriesLimit(int first, int second) {
    String _temp0 = intl.Intl.pluralLogic(first, locale: localeName, other: '$first series', one: '1 series');
    return '$_temp0, exceeding the limit of $second';
  }

  @override
  String viewUiFirstSeriesCount(int limit) {
    String _temp0 = intl.Intl.pluralLogic(limit, locale: localeName, other: '$limit series', one: '1 series');
    return 'Showing only the first $_temp0';
  }

  @override
  String get viewUiNoFiniteValues => 'No finite values';

  @override
  String viewUiTruncated(String value) {
    return 'Truncated: $value';
  }

  @override
  String viewUiExpectedCompare(int limit, String shape) {
    return 'Expected an array of 2 to $limit $shape objects';
  }

  @override
  String viewUiItemLimit(int first, int second) {
    String _temp0 = intl.Intl.pluralLogic(first, locale: localeName, other: '$first items', one: '1 item');
    return '$_temp0, exceeding the limit of $second';
  }

  @override
  String viewUiFirstItems(int limit) {
    String _temp0 = intl.Intl.pluralLogic(limit, locale: localeName, other: '$limit items', one: '1 item');
    return 'Showing only the first $_temp0';
  }

  @override
  String viewUiSkippedCompare(String shape) {
    return 'Expected $shape; item skipped';
  }

  @override
  String get viewUiSkippedItemLabel => 'Expected a non-empty string; item skipped';

  @override
  String viewUiRowLimit(int first, int second) {
    String _temp0 = intl.Intl.pluralLogic(first, locale: localeName, other: '$first rows', one: '1 row');
    return '$_temp0, exceeding the limit of $second';
  }

  @override
  String get viewUiSkippedRow => 'Expected [name, value]; row skipped';

  @override
  String get viewUiNoItems => 'No items to draw';

  @override
  String viewUiFirstRows(int limit) {
    String _temp0 = intl.Intl.pluralLogic(limit, locale: localeName, other: '$limit rows', one: '1 row');
    return 'Showing only the first $_temp0 per item';
  }

  @override
  String viewUiExpectedSteps(String shape) {
    return 'Expected a non-empty array of $shape objects';
  }

  @override
  String viewUiStepLimit(int first, int second) {
    String _temp0 = intl.Intl.pluralLogic(first, locale: localeName, other: '$first steps', one: '1 step');
    return '$_temp0, exceeding the limit of $second';
  }

  @override
  String viewUiFirstSteps(int limit) {
    String _temp0 = intl.Intl.pluralLogic(limit, locale: localeName, other: '$limit steps', one: '1 step');
    return 'Truncated: showing only the first $_temp0';
  }

  @override
  String viewUiSkippedStep(String shape) {
    return 'Expected $shape; step skipped';
  }

  @override
  String viewUiUnknownStatus(String value) {
    return 'Unknown status $value, drawn as todo; available: done, current, todo, failed';
  }

  @override
  String get viewUiNoSteps => 'No steps to draw';

  @override
  String viewUiUnknownCalloutTone(String value) {
    return 'Unknown tone $value, drawn as info; available: info, good, warn, bad';
  }

  @override
  String viewUiExpectedOptions(int limit, String shape) {
    return 'Expected an array of 1 to $limit $shape options';
  }

  @override
  String viewUiOptionLimit(int first, int second) {
    String _temp0 = intl.Intl.pluralLogic(first, locale: localeName, other: '$first options', one: '1 option');
    return '$_temp0, exceeding the limit of $second';
  }

  @override
  String viewUiFirstOptions(int limit) {
    String _temp0 = intl.Intl.pluralLogic(limit, locale: localeName, other: '$limit options', one: '1 option');
    return 'Truncated: showing only the first $_temp0';
  }

  @override
  String viewUiDuplicateLabel(String value) {
    return 'Duplicate label $value; skipped';
  }

  @override
  String get viewUiNoOptions => 'No usable options';

  @override
  String viewUiSummaryBody(String value) {
    return '[View] $value';
  }

  @override
  String viewUiSummaryTitleBody(String first, String second) {
    return '[View] $first: $second';
  }

  @override
  String get viewUiSummaryInvalid => '[View] (formatting error, couldn’t display)';

  @override
  String viewUiSummaryText(String value) {
    return 'Text: $value';
  }

  @override
  String viewUiSummaryChart(String summary) {
    return 'Chart: $summary';
  }

  @override
  String viewUiSummaryCompare(String value) {
    return 'Compare: $value';
  }

  @override
  String viewUiSummarySteps(String value) {
    return 'Steps: $value';
  }

  @override
  String viewUiSummaryCallout(String value) {
    return 'Note: $value';
  }

  @override
  String viewUiSummaryOptions(String value) {
    return 'Options: $value';
  }

  @override
  String viewUiSummaryConfirm(String first, String second) {
    return 'Confirm: $first/$second';
  }

  @override
  String viewUiReplyChoice(String value) {
    return 'Select: $value';
  }

  @override
  String viewUiReplyConfirm(String value) {
    return 'Confirm: $value';
  }

  @override
  String viewUiReplyCancel(String value) {
    return 'Cancel: $value';
  }

  @override
  String viewUiReplyOther(String value) {
    return 'Other: $value';
  }

  @override
  String get viewUiFreeTextHint => 'Other (type your own)';

  @override
  String viewUiChosenOther(String value) {
    return 'Wrote: $value';
  }

  @override
  String viewUiChosen(String value) {
    return 'Selected: $value';
  }

  @override
  String get viewUiConfirmed => 'Confirmed';

  @override
  String viewUiConfirmedValue(String value) {
    return 'Confirmed: $value';
  }

  @override
  String viewUiCancelledValue(String value) {
    return 'Cancelled: $value';
  }

  @override
  String get viewUiReplied => 'Replied';

  @override
  String get viewUiGenerating => 'Generating view';

  @override
  String get viewUiReplyAfterEnd => 'Choose when the reply is complete';

  @override
  String get viewUiExpired => 'Expired';

  @override
  String get viewUiNotStarted => 'Not started';

  @override
  String get viewUiMultiple => 'Select multiple';

  @override
  String get viewSuggestWorkspace => 'Explore workspace';

  @override
  String get viewSuggestWorkspacePrompt =>
      'Check what files and projects are in the workspace and give me a brief overview.';

  @override
  String get viewSuggestWordCount => 'Write a script';

  @override
  String get viewSuggestWordCountPrompt =>
      'Write a Python script that finds the 20 most frequent words in a text file, then run it and show me the results.';

  @override
  String get viewSuggestNode => 'New project';

  @override
  String get viewSuggestNodePrompt =>
      'Create a Node.js project in the workspace with TypeScript and a minimal unit test.';

  @override
  String get viewSuggestGit => 'Explain Git';

  @override
  String get viewSuggestGitPrompt =>
      'Use a concrete example to explain the difference between git rebase and git merge, and when to use each.';

  @override
  String get viewSuggestWorkspaceHint => 'List files and projects';

  @override
  String get viewSuggestWordCountHint => 'Count words, then run it';

  @override
  String get viewSuggestNodeHint => 'Node.js with tests';

  @override
  String get viewSuggestGitHint => 'Rebase or merge?';

  @override
  String get viewTipNext => 'Next tip';

  @override
  String viewTipLabel(String value) {
    return 'Tip: $value';
  }

  @override
  String get viewTipSteer => 'While it works, long-press Send to steer, queue or interrupt';

  @override
  String get viewTipMidRun => 'You can message mid-run — it reads it at the next step';

  @override
  String get viewTipSlash => 'Type / for commands: compact the context, switch models and more';

  @override
  String get viewTipMention => 'Type @ to reference a workspace file or another chat';

  @override
  String get viewTipReplyMenu => 'Long-press a reply to copy, quote or regenerate it';

  @override
  String get viewTipEditResend => 'Long-press your own message to edit and resend — the original stays';

  @override
  String get viewTipQuote => 'Select part of a reply and tap Quote to ask about just that';

  @override
  String get viewTipTitleDetails => 'Tap the chat title for changes, files and a terminal';

  @override
  String get viewTipContextRing => 'The ring by Send shows context use — tap it for details';

  @override
  String get viewTipDrawerMenu => 'Long-press a chat in the sidebar to pin, rename or archive it';

  @override
  String get viewTipSearch => 'On supported hosts, chat search checks message content too, not just titles';

  @override
  String get viewTipSettingsSearch => 'Long-press Settings in the sidebar to search settings';

  @override
  String get viewTipQuickPanel => 'Swipe left on a chat to open the quick panel';

  @override
  String get viewTipFolderNewChat => 'Long-press a folder in the sidebar to start a chat inside it';

  @override
  String get viewTipSwitchHost => 'Tap the host name at the sidebar\'s foot to switch to DSH on your computer';

  @override
  String get viewTipPasteImage => 'Screenshots and stickers from your keyboard can go straight into the composer';

  @override
  String get viewTipLauncher => 'Long-press the app icon to ask by voice or start a new chat';

  @override
  String get viewTipPetBubble => 'When the pet pops a bubble, tap it to jump to the chat that\'s waiting';

  @override
  String get viewTipPetPlay => 'Tap the pet three times to tickle it; long-press to swap it';

  @override
  String get viewTipActivityStrip => 'While it works, tap the status strip to see this turn\'s full trace';

  @override
  String get viewTipImageZoom => 'In the image viewer, double-tap or pinch to zoom; long-press to save';

  @override
  String get viewTipQueuedRecall => 'A queued message can be pulled back into the composer to edit';

  @override
  String get viewTipKeyboard => 'With a keyboard: Ctrl+Enter sends, Esc twice stops';

  @override
  String get viewTipShareIn => 'Share text or images from another app to DSH Go to start a chat';

  @override
  String get viewTipShareSelect => 'When sharing a chat, long-press and slide to pick several messages at once';

  @override
  String get viewTipChartDrag => 'Drag across a chart in a reply to read each point';

  @override
  String get viewTipCopyPath => 'Long-press a file in a changes card to copy its path';

  @override
  String get viewTipCompanion => 'The Companion Room lives in the Switch Host sheet';

  @override
  String get viewTipAnswerInline => 'When the AI asks you something, just type the answer in the composer';

  @override
  String get viewTipWallpaper => 'Wallpapers can be dragged, zoomed, blurred and dimmed';

  @override
  String get viewTipModelHere => 'Pick the model, preset and permissions right here — for this chat only';

  @override
  String get viewNewChatFolder => 'Folder';

  @override
  String get viewNewChatPresetTitle => 'Preset for this chat';

  @override
  String get viewNewChatPermissionTitle => 'Permissions for this chat';

  @override
  String get viewNewChatDefault => 'Default';

  @override
  String get viewNewChatUnavailable => 'Unavailable';

  @override
  String get viewNewChatChange => 'Change';

  @override
  String get viewNewChatModesFailed => 'Couldn’t set the preset or permissions. The message wasn’t sent.';

  @override
  String get viewGreetingMorning => 'Good morning';

  @override
  String get viewGreetingNoon => 'Good afternoon';

  @override
  String get viewGreetingAfternoon => 'Good afternoon';

  @override
  String get viewGreetingEvening => 'Good evening';

  @override
  String get viewGreetingNight => 'It’s late';

  @override
  String get viewEmptySubtitle => 'What would you like to do today?';

  @override
  String get viewEmptyStarting => 'Starting engine…';

  @override
  String get viewEmptyConnecting => 'Connecting to engine…';

  @override
  String get viewEmptyDisconnected => 'Engine not connected';

  @override
  String get viewEmptyReconnect => 'Reconnect';

  @override
  String viewEmptyWorkspace(String value) {
    return 'In “$value”';
  }

  @override
  String get viewEmptySwitchWorkspace => 'Switch workspace';

  @override
  String get viewEmptyHostDefaultDirectory => 'Host default folder';

  @override
  String get viewScheduleTitle => 'Automations';

  @override
  String get viewScheduleRefreshFailed => 'Couldn’t refresh';

  @override
  String get viewScheduleNone => 'No active automations';

  @override
  String viewScheduleNext(String value) {
    return 'Next $value';
  }

  @override
  String get viewScheduleUntitled => 'Untitled automation';

  @override
  String get viewScheduleSendFailed => 'Couldn’t send';

  @override
  String get viewScheduleEnded => 'Ended';

  @override
  String get viewScheduleUpcoming => 'Up next';

  @override
  String get viewScheduleSending => 'Sending…';

  @override
  String get viewScheduleRunNow => 'Run now';

  @override
  String get viewScheduleManage => 'Manage';

  @override
  String viewScheduleToday(String value) {
    return 'Today $value';
  }

  @override
  String viewScheduleTomorrow(String value) {
    return 'Tomorrow $value';
  }

  @override
  String viewScheduleYesterday(String value) {
    return 'Yesterday $value';
  }

  @override
  String viewScheduleWeekday(String first, String second) {
    return '$first $second';
  }

  @override
  String get viewScheduleDue => 'Due now';

  @override
  String viewScheduleDaysAhead(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count days', one: '1 day');
    return 'In $_temp0';
  }

  @override
  String viewScheduleDaysOverdue(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count days', one: '1 day');
    return '$_temp0 overdue';
  }

  @override
  String viewScheduleSingleLabel(String title) {
    return 'Automation: $title';
  }

  @override
  String viewScheduleCountLabel(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count automations', one: '1 automation');
    return '$_temp0';
  }

  @override
  String get viewModelSelect => 'Choose model';

  @override
  String get viewModelThinkingOff => 'Off';

  @override
  String get viewModelThinkingMinimal => 'Minimal';

  @override
  String get viewModelThinkingLow => 'Low';

  @override
  String get viewModelThinkingMedium => 'Medium';

  @override
  String get viewModelThinkingHigh => 'High';

  @override
  String get viewModelThinkingMax => 'Max';

  @override
  String viewModelLabel(String value) {
    return 'Model: $value';
  }

  @override
  String viewModelEffortLabel(String value) {
    return 'Thinking effort $value';
  }

  @override
  String get viewModelLoadFailed => 'Couldn’t load models';

  @override
  String get viewModelDisconnected => 'Engine not connected';

  @override
  String get viewModelConnectHint => 'Connect to choose a model';

  @override
  String get viewModelEffort => 'Thinking effort';

  @override
  String get viewModelKeyRequired => 'API key needed';

  @override
  String get viewModelProvidersHint => 'Supports DeepSeek and other model providers';

  @override
  String get viewModelEnterKey => 'Enter API key';

  @override
  String get viewModelAddProvider => 'Add provider';

  @override
  String get viewModelNone => 'No models available';

  @override
  String get viewModelKeyHint => 'Key may not be active yet or has expired';

  @override
  String get viewModelManageProviders => 'Manage providers';

  @override
  String get viewContinuePrompt => 'Continue the chat attached here:';

  @override
  String viewContinueRange(int first, int second, int third) {
    String _temp0 = intl.Intl.pluralLogic(third, locale: localeName, other: '$third turns', one: '1 turn');
    return 'Turns $first–$second of $_temp0';
  }

  @override
  String viewContinueHeader(String value) {
    return '> Shared DSH Go chat · $value\n';
  }

  @override
  String get viewContinueUser => '\n## User\n\n';

  @override
  String viewImageCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count images', one: '1 image');
    return '$_temp0';
  }

  @override
  String viewContinueAttachments(String value) {
    return '\n(Attachments: $value)\n';
  }

  @override
  String get viewContinueAssistant => '\n## Assistant\n\n';

  @override
  String get viewContinueInterrupted => '\n(Reply interrupted)\n';

  @override
  String get viewContinueFailed => '(Failed)';

  @override
  String get viewContinueDeclined => '(Declined)';

  @override
  String get viewContinueCancelled => '(Cancelled)';

  @override
  String get viewLinkWeek => '7 days';

  @override
  String get viewLinkMonth => '30 days';

  @override
  String get viewLinkForever => 'Forever';

  @override
  String get viewShareChat => 'Chat';

  @override
  String get viewShareNoPermission => 'No storage permission. Couldn’t save.';

  @override
  String get viewShareOpenFailed => 'Couldn’t open share sheet';

  @override
  String get viewShareLinkFailed => 'Couldn’t create link. Try again later.';

  @override
  String viewShareLinkText(String first, String second) {
    return '“$first” · DSH Go chat\n$second';
  }

  @override
  String get viewShareEmpty => 'This chat has no content yet';

  @override
  String viewShareMessageCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count messages', one: '1 message');
    return '$_temp0';
  }

  @override
  String viewShareToolCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count tool calls', one: '1 tool call');
    return '$_temp0';
  }

  @override
  String get viewShareFileHint => 'Replay and continue in DSH Go';

  @override
  String get viewShareWebHint => 'Opens in any browser, even offline';

  @override
  String get viewShareMarkdownHint => 'Plain text, readable anywhere';

  @override
  String get viewShareLinkHint => 'End-to-end encrypted. The server can’t see your content.';

  @override
  String get viewSharePreview => 'Preview';

  @override
  String get viewShareWhole => 'Entire chat';

  @override
  String get viewShareScopeReply => 'This reply';

  @override
  String get viewShareScopePicked => 'Selected';

  @override
  String get viewShareThinking => 'Thinking';

  @override
  String get viewShareIncludeTools => 'Tool calls';

  @override
  String get viewShareChatFile => 'Chat file';

  @override
  String get viewShareWebPage => 'Web page';

  @override
  String get viewShareLink => 'Link';

  @override
  String get viewShareAsImage => 'Image';

  @override
  String get viewShareAsFile => 'File';

  @override
  String get viewShareAsText => 'Text';

  @override
  String get viewShareRedacted => 'Secrets hidden';

  @override
  String get viewShareAdjust => 'Edit';

  @override
  String viewShareTooLarge(int value) {
    return 'Over $value MB. Select fewer messages.';
  }

  @override
  String get viewShareCreateLink => 'Create link';

  @override
  String get viewShareStop => 'Stop sharing';

  @override
  String get viewShareStopTitle => 'Stop sharing?';

  @override
  String get viewShareStopped => 'Sharing stopped';

  @override
  String get viewQrCode => 'QR code';

  @override
  String viewShareTurn(int value) {
    return 'Turn $value';
  }

  @override
  String get viewReplayContinue => 'Continue chat';

  @override
  String viewReplayTurns(int first, int second) {
    return 'Turns $first–$second';
  }

  @override
  String viewReplaySeconds(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count sec', one: '1 sec');
    return '$_temp0';
  }

  @override
  String viewReplayMinutes(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count min', one: '1 min');
    return '$_temp0';
  }

  @override
  String get viewReplayFull => 'Full chat';

  @override
  String get viewReplayPause => 'Pause';

  @override
  String get viewReplayRestart => 'Replay';

  @override
  String get viewReplayPlay => 'Play';

  @override
  String viewReplaySpeed(int value) {
    return 'Speed $value×';
  }

  @override
  String get viewTemplatePaper => 'Paper';

  @override
  String get viewTemplateGlass => 'Glass';

  @override
  String get viewTemplateCard => 'Card';

  @override
  String get viewShareProjectQr => 'Project QR code';

  @override
  String get viewShareBrandLine => 'DSH on your phone · Scan to get it';

  @override
  String get viewShareBrandLineNoQr => 'DSH on your phone';

  @override
  String viewShareSteps(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count steps', one: '1 step');
    return '$_temp0';
  }

  @override
  String get viewShareWebSearch => 'Web search';

  @override
  String get viewShareOpenPage => 'Open web page';

  @override
  String get viewShareRunCommand => 'Run command';

  @override
  String get viewShareReadFile => 'View file';

  @override
  String get viewShareEditFile => 'Edit file';

  @override
  String get viewShareSubagent => 'Subagent';

  @override
  String get viewShareSkill => 'Use skill';

  @override
  String get viewSharePresentFiles => 'Present files';

  @override
  String get viewShareWorkflow => 'Workflow';

  @override
  String get viewSharePlugin => 'Call plugin';

  @override
  String get viewShareStars => 'Stars';

  @override
  String viewSharePluginTitle(String value) {
    return 'DSH plugin “$value”';
  }

  @override
  String viewShareInstallCommand(String value) {
    return 'Install: dsh plugin add $value';
  }

  @override
  String viewSharePhoneInstall(String value) {
    return 'Install on your phone: $value';
  }

  @override
  String get viewShareImages => 'Images';

  @override
  String get viewSharePickMessages => 'Select messages';

  @override
  String viewShareDoneCount(int count) {
    return 'Done ($count)';
  }

  @override
  String get viewShareImageMarker => '[Image]';

  @override
  String viewShareImagesMarker(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count images', one: '1 image');
    return '[$_temp0]';
  }

  @override
  String get viewShareYou => 'You';

  @override
  String get viewShareImageFailed => 'Couldn’t create image. Try again.';

  @override
  String get viewShareQuestion => 'Question';

  @override
  String get viewShareModelSteps => 'Model and steps';

  @override
  String get viewShareImagePreview => 'Share image preview';

  @override
  String get viewShareSaveImage => 'Save image';

  @override
  String viewScheduleHoursAhead(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count h', one: '1 h');
    return 'In $_temp0';
  }

  @override
  String viewScheduleHoursOverdue(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count h', one: '1 h');
    return '$_temp0 overdue';
  }

  @override
  String viewScheduleMinutesAhead(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count min', one: '1 min');
    return 'In $_temp0';
  }

  @override
  String viewScheduleMinutesOverdue(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count min', one: '1 min');
    return '$_temp0 overdue';
  }

  @override
  String viewScheduleSecondsAhead(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count sec', one: '1 sec');
    return 'In $_temp0';
  }

  @override
  String viewScheduleSecondsOverdue(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count sec', one: '1 sec');
    return '$_temp0 overdue';
  }

  @override
  String viewScheduleDate(String date, String clock) {
    return '$date $clock';
  }

  @override
  String viewScheduleYearDate(String year, String date, String clock) {
    return '$date, $year $clock';
  }

  @override
  String viewScheduleWeekdayName(String day) {
    String _temp0 = intl.Intl.selectLogic(day, {
      '1': 'Mon',
      '2': 'Tue',
      '3': 'Wed',
      '4': 'Thu',
      '5': 'Fri',
      '6': 'Sat',
      'other': 'Sun',
    });
    return '$_temp0';
  }

  @override
  String viewReplayDate(String month, int day) {
    String _temp0 = intl.Intl.selectLogic(month, {
      '1': 'Jan',
      '2': 'Feb',
      '3': 'Mar',
      '4': 'Apr',
      '5': 'May',
      '6': 'Jun',
      '7': 'Jul',
      '8': 'Aug',
      '9': 'Sep',
      '10': 'Oct',
      '11': 'Nov',
      '12': 'Dec',
      'other': '$month',
    });
    return '$_temp0 $day';
  }

  @override
  String viewReplayHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count h', one: '1 h');
    return '$_temp0';
  }

  @override
  String viewReplayHoursMinutes(int hours, int minutes) {
    String _temp0 = intl.Intl.pluralLogic(hours, locale: localeName, other: '$hours h', one: '1 h');
    String _temp1 = intl.Intl.pluralLogic(minutes, locale: localeName, other: '$minutes min', one: '1 min');
    return '$_temp0 $_temp1';
  }

  @override
  String viewUiHundredMillion(String value) {
    return '${value}B';
  }

  @override
  String viewUiTenThousand(String value) {
    return '${value}K';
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
    return 'Invalid JSON ($message, near character $offset)';
  }

  @override
  String get viewUiUnavailableChart => 'Can’t display chart';

  @override
  String get viewUiUnavailableMetric => 'Can’t display metric';

  @override
  String get viewUiUnavailableCompare => 'Can’t display comparison';

  @override
  String get viewUiUnavailableSteps => 'Can’t display steps';

  @override
  String get viewUiUnavailableCallout => 'Can’t display note';

  @override
  String get viewUiUnavailableOptions => 'Can’t display options';

  @override
  String get viewUiUnavailableConfirm => 'Can’t display confirmation';

  @override
  String get viewUiUnavailableText => 'Can’t display text';

  @override
  String get viewUiUnavailableGroup => 'Can’t display this group';

  @override
  String get viewUiUnavailablePart => 'Can’t display this section';

  @override
  String viewScheduleSingleNextLabel(String title, String when) {
    return 'Automation: $title, next $when';
  }

  @override
  String viewScheduleCountNextLabel(int count, String when) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count automations', one: '1 automation');
    return '$_temp0, next $when';
  }

  @override
  String get viewUiSkippedStepLabel => 'Expected a string; step skipped';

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
  String get viewModelThinkingXhigh => 'Extra high';

  @override
  String viewUiDialectWebOnly(String kind) {
    return '$kind · View in DSH Web';
  }

  @override
  String get viewUiDialectKindInteractive => 'Interactive part';

  @override
  String get viewUiDialectKindChart => 'Chart';

  @override
  String get viewUiDialectKindDiagram => 'Diagram';

  @override
  String get viewUiDialectKindImage => 'Image';

  @override
  String get viewUiDialectKindAudio => 'Audio';

  @override
  String get viewUiDialectKindVideo => 'Video';

  @override
  String get viewUiDialectKindScene => '3D scene';

  @override
  String get viewUiDialectKindFiles => 'File tree';

  @override
  String get viewUiDialectKindMap => 'Map';

  @override
  String get viewUiDialectKindOther => 'This part';

  @override
  String get viewUiDialectInvalid => 'This block shows in DSH Web';

  @override
  String get viewUiDialectNote => 'Shown in DSH Web';

  @override
  String get viewShowSource => 'View source';

  @override
  String get viewShowRendered => 'View rendered';

  @override
  String get viewPageClosed => 'Page closed';

  @override
  String get viewPreviewBackdrop => 'Change background';

  @override
  String get viewAudioUnsupported => 'Can’t play this audio directly on this device';

  @override
  String viewZipSummary(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count files', one: '1 file');
    return '$_temp0 · $size unpacked';
  }

  @override
  String get viewZipFilter => 'Filter files';

  @override
  String get viewZipNoMatch => 'No matching files';

  @override
  String get viewZipEmpty => 'This archive is empty';

  @override
  String get viewZipUnreadable => 'Couldn’t read what’s in this archive';

  @override
  String get viewZipEncrypted => 'Encrypted';

  @override
  String get viewAudioBack => 'Back 15 seconds';

  @override
  String get viewAudioForward => 'Forward 15 seconds';

  @override
  String get viewPlaybackSpeed => 'Playback speed';

  @override
  String get viewUiPlotRange => 'Write the range as [min, max]';

  @override
  String get viewUiPlotEmpty => 'Nothing to draw: no function, point or mark';

  @override
  String get viewUiQuizAnswer => 'answer must name an option: its index from 0, or its text';

  @override
  String viewUiSummaryPlot(String value) {
    return 'Plot: $value';
  }

  @override
  String viewUiSummaryQuiz(String value) {
    return 'Quiz: $value';
  }

  @override
  String viewUiReplyForm(String value) {
    return 'Submit: $value';
  }

  @override
  String get viewUiSubmitted => 'Submitted';

  @override
  String viewUiSubmittedValue(String value) {
    return 'Submitted: $value';
  }

  @override
  String get viewUiSubmitAfterEnd => 'Submit when the reply is complete';

  @override
  String get viewUiQuizCorrect => 'Correct';

  @override
  String get viewUiQuizWrong => 'Not quite';

  @override
  String viewUiQuizAnswerIs(String value) {
    return 'Answer: $value';
  }

  @override
  String get viewUiQuizCheck => 'Check';

  @override
  String get viewUiQuizRetry => 'Try again';

  @override
  String get viewUiQuizPickAll => 'Pick all that apply';

  @override
  String get viewChartArea => 'Area chart';

  @override
  String get viewAppUntitled => 'Mini app';

  @override
  String get viewAppStreaming => 'Writing a mini app';

  @override
  String get viewAppWriting => 'Writing';

  @override
  String viewAppLines(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count lines', one: '1 line');
    return '$_temp0';
  }

  @override
  String get viewAppIncomplete => 'The mini app wasn’t finished';

  @override
  String viewAppTooLarge(int size, int limit) {
    return 'This mini app is $size KB, over the $limit KB limit, so it didn’t run';
  }

  @override
  String get viewAppUnsupported => 'Mini apps can’t run on this device. Here’s its source.';

  @override
  String get viewAppStarting => 'Starting the mini app';

  @override
  String get viewAppTapToRun => 'Tap to run';

  @override
  String get viewAppInFullscreen => 'Running full screen';

  @override
  String get viewAppFullscreen => 'Full screen';

  @override
  String get viewAppReload => 'Run again';

  @override
  String get viewAppSource => 'Source';

  @override
  String get viewAppClosed => 'Mini app stopped';

  @override
  String viewAppErrors(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count errors', one: '1 error');
    return '$_temp0';
  }

  @override
  String get viewAppFix => 'Ask AI to fix';

  @override
  String viewAppFixMessage(String title, String errors) {
    return 'The mini app “$title” ran into errors:\n$errors\nPlease fix them and send the complete dsh-app again.';
  }

  @override
  String viewAppOpenLink(String host) {
    return 'Open $host in the browser?';
  }

  @override
  String get viewAppOk => 'OK';

  @override
  String get viewAppLeft => 'The app tried to leave its page and was loaded again';

  @override
  String get viewChartScatter => 'Scatter chart';

  @override
  String get viewChartBubble => 'Bubble chart';

  @override
  String get viewChartRadar => 'Radar chart';

  @override
  String get viewChartGauge => 'Gauge';

  @override
  String get viewChartHeatmap => 'Heatmap';

  @override
  String get viewChartStackedBar => 'Stacked bar chart';

  @override
  String get viewChartStackedHorizontalBar => 'Stacked horizontal bar chart';

  @override
  String get viewChartStackedArea => 'Stacked area chart';

  @override
  String get viewChartCombo => 'Bar and line chart';

  @override
  String viewChartUnitRight(String value) {
    return 'Right axis: $value';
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
  String get viewChartSize => 'Size';

  @override
  String viewChartTarget(String value) {
    return 'Target $value';
  }

  @override
  String get viewChartNoData => 'No data';

  @override
  String viewChartPointsSemantics(int count, String xLow, String xHigh, String yLow, String yHigh) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count points', one: '1 point');
    return '$_temp0, x from $xLow to $xHigh, y from $yLow to $yHigh';
  }

  @override
  String viewChartTrendSemantics(String value) {
    return 'trend slope $value';
  }

  @override
  String viewChartGaugeSemantics(String value, String low, String high) {
    return '$value, range $low to $high';
  }

  @override
  String viewChartHeatSemantics(int rows, int columns, String high, String low) {
    String _temp0 = intl.Intl.pluralLogic(rows, locale: localeName, other: '$rows rows', one: '1 row');
    String _temp1 = intl.Intl.pluralLogic(columns, locale: localeName, other: '$columns columns', one: '1 column');
    return '$_temp0 × $_temp1, highest $high, lowest $low';
  }

  @override
  String viewChartSummaryPoints(String kind, int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count points', one: '1 point');
    return '$kind, $_temp0';
  }

  @override
  String viewChartSummaryHeat(int rows, int columns, String where, String value) {
    return 'Heatmap $rows×$columns, highest $where=$value';
  }

  @override
  String viewChartUnknownKind(String value) {
    return 'Unknown chart $value, drawn as bars; available: bar, hbar, line, area, donut, scatter, radar, gauge, heatmap, gantt, funnel, waterfall, boxplot, candlestick';
  }

  @override
  String viewChartRadarAxes(int count) {
    return 'A radar chart needs 3–12 axes (categories), this one has $count; drawn as bars';
  }

  @override
  String get viewChartStackedKinds => 'Only bar, hbar and area charts stack; stacked ignored';

  @override
  String get viewChartSkippedPoints => 'Expected an array of points, each with an x and a y; series skipped';

  @override
  String viewChartBadPoints(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count points lack', one: '1 point lacks');
    return '$_temp0 a finite x and y; skipped';
  }

  @override
  String viewChartPointLimit(int first, int second) {
    String _temp0 = intl.Intl.pluralLogic(first, locale: localeName, other: '$first points', one: '1 point');
    return '$_temp0, exceeding the limit of $second';
  }

  @override
  String viewChartGaugeRange(String low, String high) {
    return 'max must be above min; using $low to $high';
  }

  @override
  String viewChartBadBands(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count bands lack', one: '1 band lacks');
    return '$_temp0 to or tone; ignored';
  }

  @override
  String get viewChartExpectedMatrix => 'Expected rows of numbers (an array of arrays)';

  @override
  String viewChartHeatLimit(int max, int maxRows, int maxColumns, int rows, int columns) {
    return 'A heatmap holds at most $maxRows rows, $maxColumns columns and $max cells; drawing only the first $rows rows and $columns columns';
  }

  @override
  String viewChartFirstCells(int rows, int columns) {
    return 'Drawing only the first $rows × $columns cells';
  }

  @override
  String get viewChartGantt => 'Gantt chart';

  @override
  String get viewChartFunnel => 'Funnel chart';

  @override
  String get viewChartWaterfall => 'Waterfall chart';

  @override
  String get viewChartBoxplot => 'Box plot';

  @override
  String get viewChartCandlestick => 'Candlestick chart';

  @override
  String get viewChartToday => 'Today';

  @override
  String get viewChartMilestone => 'Milestone';

  @override
  String get viewChartProgress => 'Progress';

  @override
  String viewChartDayCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count days', one: '1 day');
    return '$_temp0';
  }

  @override
  String viewChartHoursText(String value) {
    return '$value h';
  }

  @override
  String viewChartDateRange(String from, String to) {
    return '$from – $to';
  }

  @override
  String viewChartTaskSemantics(String name, String from, String to) {
    return '$name: $from to $to';
  }

  @override
  String viewChartProgressSemantics(String value) {
    return 'progress $value';
  }

  @override
  String viewChartMilestoneSemantics(String name, String at) {
    return '$name: $at, milestone';
  }

  @override
  String viewChartSummaryGantt(int count, String from, String to) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Gantt chart, $count tasks',
      one: 'Gantt chart, 1 task',
    );
    return '$_temp0, $from to $to';
  }

  @override
  String get viewChartShareOfFirst => 'Of the first stage';

  @override
  String get viewChartConversion => 'Conversion';

  @override
  String viewChartStageSemantics(String label, String value, String rate) {
    return '$label $value, conversion $rate';
  }

  @override
  String get viewChartRunningTotal => 'Running total';

  @override
  String viewChartStepSemantics(String label, String change, String total) {
    return '$label $change, running total $total';
  }

  @override
  String viewChartTotalSemantics(String label, String total) {
    return '$label: total $total';
  }

  @override
  String get viewChartMin => 'Min';

  @override
  String get viewChartQ1 => 'Q1';

  @override
  String get viewChartMedian => 'Median';

  @override
  String get viewChartQ3 => 'Q3';

  @override
  String get viewChartMax => 'Max';

  @override
  String viewChartOutliers(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count outliers', one: '1 outlier');
    return '$_temp0';
  }

  @override
  String viewChartSampleCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count values', one: '1 value');
    return '$_temp0';
  }

  @override
  String viewChartBoxSemantics(String label, String min, String q1, String median, String q3, String max) {
    return '$label: min $min, Q1 $q1, median $median, Q3 $q3, max $max';
  }

  @override
  String viewChartMedianOf(String label, String value) {
    return '$label median $value';
  }

  @override
  String get viewChartOpen => 'Open';

  @override
  String get viewChartHigh => 'High';

  @override
  String get viewChartLow => 'Low';

  @override
  String get viewChartClose => 'Close';

  @override
  String get viewChartVolume => 'Volume';

  @override
  String get viewChartChange => 'Change';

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
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count candles', one: '1 candle');
    return '$_temp0, $from to $to: high $high, low $low, last close $close, change $change';
  }

  @override
  String viewChartSummaryCandles(int count, String close, String change) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count candles', one: '1 candle');
    return '$_temp0, last close $close ($change)';
  }

  @override
  String get viewChartExpectedTasks => 'Expected an array of tasks, each with a name, a start, and an end or days';

  @override
  String viewChartBadTasks(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count tasks have', one: '1 task has');
    return '$_temp0 no readable start date (such as 2026-12-01); skipped';
  }

  @override
  String viewChartTaskSwapped(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count tasks end', one: '1 task ends');
    return '$_temp0 before they start; swapped';
  }

  @override
  String get viewChartBadDate => 'Expected a date, such as 2026-12-01';

  @override
  String viewChartItemLimit(int count, int limit) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count items', one: '1 item');
    return '$_temp0, over the limit of $limit';
  }

  @override
  String viewChartFirstItems(int limit) {
    return 'Drawing only the first $limit';
  }

  @override
  String get viewChartExpectedStages => 'Expected an array of stages, each with a label and a value';

  @override
  String viewChartNegativeStages(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count stages are', one: '1 stage is');
    return '$_temp0 below 0; drawn as 0';
  }

  @override
  String get viewChartExpectedSteps =>
      'Expected an array of steps, each with a label and a value; mark a total with total: true';

  @override
  String get viewChartExpectedBoxes => 'Expected boxes, each with values, or min, q1, median, q3 and max';

  @override
  String viewChartBadBoxes(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count boxes have', one: '1 box has');
    return '$_temp0 no numbers to read; skipped';
  }

  @override
  String viewChartBoxOrder(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count boxes have', one: '1 box has');
    return '$_temp0 its five numbers out of order; sorted';
  }

  @override
  String viewChartBoxValueLimit(int limit) {
    return 'Reading at most $limit values per box';
  }

  @override
  String get viewChartExpectedCandles => 'Expected an array of candles, each with t, o, h, l and c';

  @override
  String viewChartBadCandles(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count candles lack',
      one: '1 candle lacks',
    );
    return '$_temp0 a finite open, high, low and close; skipped';
  }

  @override
  String viewChartCandleRange(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count candles have', one: '1 candle has');
    return '$_temp0 a high or low inside its open and close; widened';
  }

  @override
  String viewChartLastCandles(int limit) {
    return 'Drawing only the latest $limit';
  }

  @override
  String get viewChartOutliersName => 'Outliers';

  @override
  String get viewChartCountName => 'Values';

  @override
  String get viewChartQuartiles => 'Quartiles';

  @override
  String get viewChartWhiskers => 'Whiskers';

  @override
  String viewChartLongTasks(int count, int years) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tasks are longer than $years years; drawn as $years years',
      one: '1 task is longer than $years years; drawn as $years years',
    );
    return '$_temp0';
  }

  @override
  String get viewFullOpen => 'View full screen';

  @override
  String get viewFullReset => 'Reset view';

  @override
  String get viewFullPlotHint => 'Pinch to zoom · drag to pan · double-tap to reset';

  @override
  String get viewFullChartHint => 'Pinch to zoom · swipe sideways';

  @override
  String get viewFullChart => 'Chart';

  @override
  String get viewFullPlot => 'Plot';

  @override
  String get viewFullTable => 'Table';

  @override
  String get viewCardShareImage => 'Share image';

  @override
  String get viewCardCopyText => 'Copy text';

  @override
  String get viewCardCopyData => 'Copy data';

  @override
  String viewTimerAlarmText(String length) {
    return '$length done';
  }

  @override
  String viewTimerAlarmHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count hours', one: '1 hour');
    return '$_temp0';
  }

  @override
  String viewTimerAlarmMinutes(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count minutes', one: '1 minute');
    return '$_temp0';
  }

  @override
  String viewTimerAlarmSeconds(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count seconds', one: '1 second');
    return '$_temp0';
  }

  @override
  String get viewTimerAlarmChannel => 'Timers';

  @override
  String get viewTimerAlarmOff =>
      'Notifications are off, so a timer can\'t tell you it\'s done while DSH Go is in the background';

  @override
  String get viewTimerAlarmSettings => 'Turn on';

  @override
  String get viewUiTimerStart => 'Start';

  @override
  String get viewUiTimerPause => 'Pause';

  @override
  String get viewUiTimerResume => 'Resume';

  @override
  String get viewUiTimerReset => 'Reset';

  @override
  String get viewUiTimerPaused => 'Paused';

  @override
  String get viewUiTimerDone => 'Time\'s up';

  @override
  String viewUiTimerDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'days', one: 'day');
    return '$_temp0';
  }

  @override
  String get viewUiTimerLeftTitle => 'Countdown';

  @override
  String get viewUiTimerSinceTitle => 'Since';

  @override
  String viewUiTimerLeft(int days, String rest) {
    String _temp0 = intl.Intl.pluralLogic(days, locale: localeName, other: '$days days', one: '1 day');
    return '$_temp0 $rest left';
  }

  @override
  String viewUiTimerSince(int days, String rest) {
    String _temp0 = intl.Intl.pluralLogic(days, locale: localeName, other: '$days days', one: '1 day');
    return '$_temp0 $rest ago';
  }

  @override
  String get viewUiTimerUntil => 'A countdown needs a time it can read (such as 2026-12-31T00:00:00+08:00)';

  @override
  String get viewUiTimerSeconds => 'A timer runs from 1 second to 1 day';

  @override
  String viewUiSummaryTimer(String value) {
    return 'Timer: $value';
  }

  @override
  String viewUiChecklistFirst(int limit) {
    return 'Showing the first $limit items';
  }

  @override
  String viewUiChecklistProgress(int done, int total) {
    return '$done/$total';
  }

  @override
  String get viewUiChecklistAllDone => 'All done';

  @override
  String get viewUiChecklistClear => 'Clear ticks';

  @override
  String viewUiSummaryChecklist(String value) {
    return 'Checklist: $value';
  }

  @override
  String viewUiSummaryApp(String value) {
    return '[Mini app] $value';
  }

  @override
  String get visitCalendarTitle => 'Days you came by';

  @override
  String get visitStreakLabel => 'In a row';

  @override
  String visitDaysUnit(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'days', one: 'day');
    return '$_temp0';
  }

  @override
  String get visitThisMonth => 'This month';

  @override
  String get visitInAll => 'In all';

  @override
  String get visitMonthPrevious => 'Previous month';

  @override
  String get visitMonthNext => 'Next month';

  @override
  String visitDayCame(String date) {
    return '$date, came by';
  }

  @override
  String get visitMilestoneFirst => 'Your first bubble — welcome to the sea';

  @override
  String get visitMilestone3 => 'Three days in a row — the whale remembers you';

  @override
  String get visitMilestone7 => 'A whole week — a familiar face by the sea';

  @override
  String get visitMilestone14 => 'Two weeks straight — even the waves know you';

  @override
  String get visitMilestone30 => 'Thirty days — a month of bubbles';

  @override
  String get visitMilestone100 => 'A hundred days — part of this sea is yours';

  @override
  String get visitMilestone365 => 'A whole year — thank you for every day';

  @override
  String visitTopLine(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count days here', one: '$count day here');
    return '$_temp0';
  }

  @override
  String visitStarsLine(int stars) {
    final intl.NumberFormat starsNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String starsString = starsNumberFormat.format(stars);

    return '$starsString stars on GitHub';
  }

  @override
  String get talkHeatPastYear => 'Conversations this past year';

  @override
  String talkHeatTurnsUnit(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'turns', one: 'turn');
    return '$_temp0';
  }

  @override
  String get talkHeatLess => 'Less';

  @override
  String get talkHeatMore => 'More';

  @override
  String talkHeatBest(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Most in a day: $count turns',
      one: 'Most in a day: 1 turn',
    );
    return '$_temp0';
  }

  @override
  String get talkHeatEmpty => 'Have a chat and today\'s square lights up';

  @override
  String get talkHeatFilling => 'Reading back earlier chats…';

  @override
  String get voiceSettingsTitle => 'Voice';

  @override
  String get voiceModeAuto => 'Automatic';

  @override
  String get voiceModeSystem => 'System';

  @override
  String get voiceModeEngine => 'Voice model';

  @override
  String get voiceModeAutoHint =>
      'Uses DeepSeek when you’re signed in or have an API key, otherwise the voice model or the phone’s service';

  @override
  String get voiceModeSystemHint => 'Use the recognition service selected on this phone';

  @override
  String get voiceModeEngineHint => 'Recognizes speech with the engine’s voice model';

  @override
  String get voiceRemoteHint =>
      'Send recordings to the current remote host for recognition by its model or cloud service';

  @override
  String get voiceRemoteNotReady =>
      'Speech recognition isn’t ready on this host. Check voice settings or choose another method.';

  @override
  String get voiceRemoteUnavailable => 'Speech recognition isn’t supported or enabled on this host';

  @override
  String get voiceRemoteFooter =>
      'Downloading a model or changing the host’s default service won’t change the recognition method above.';

  @override
  String get voiceRemoteCloud => 'Cloud service';

  @override
  String get voiceRemoteUse => 'Set default';

  @override
  String get voiceFallbackStarted => 'Switched to the voice model. Please speak again.';

  @override
  String get voiceChooseSystem => 'Select a speech recognition service in system settings';

  @override
  String get voiceConfigureEngine => 'Download the voice model in voice settings first';

  @override
  String get voiceConfigureEither => 'The phone’s service isn’t available. Download the voice model in voice settings.';

  @override
  String get voiceErrorNetworkTimeout => 'Speech recognition timed out. Check your connection.';

  @override
  String get voiceErrorNetwork => 'Speech recognition could not connect to the network';

  @override
  String get voiceErrorAudio => 'Audio recording failed. Check the microphone.';

  @override
  String get voiceErrorServer => 'The system speech service failed. Try again later.';

  @override
  String get voiceErrorClient => 'Could not start system recognition. Check the speech service.';

  @override
  String get voiceErrorSpeechTimeout => 'No speech was detected. Please speak again.';

  @override
  String get voiceErrorNoMatch => 'Didn’t catch that. Try again.';

  @override
  String get voiceErrorBusy => 'The system speech service is busy. Try again later.';

  @override
  String get voiceErrorPermission => 'Voice input needs microphone access';

  @override
  String get voiceErrorTooManyRequests => 'Too many speech requests. Try again later.';

  @override
  String get voiceErrorDisconnected => 'The system speech service disconnected';

  @override
  String get voiceErrorLanguageUnsupported => 'System recognition does not support this language';

  @override
  String get voiceErrorLanguageUnavailable => 'Download this language in the speech service first';

  @override
  String get voiceErrorSupportCheck => 'The speech service cannot check recognition support';

  @override
  String get voiceErrorDownloadEvents => 'The speech service cannot report model download progress';

  @override
  String voiceErrorUnknown(int code) {
    return 'Speech service error $code. Try another recognition service.';
  }

  @override
  String get voiceSettingsFailed => 'Couldn’t read speech settings. Try again.';

  @override
  String get voiceModeSection => 'Recognition';

  @override
  String get voiceModelSection => 'Voice model';

  @override
  String get voiceModelFooter =>
      'Once downloaded, Chinese, English, Cantonese, Japanese and Korean are recognized on the phone; recordings stay on it.';

  @override
  String get voiceModelWaiting => 'Available once the engine is running';

  @override
  String get voiceModelUnsupported => 'This engine has no voice model';

  @override
  String get voiceModelAbsent => 'Not downloaded';

  @override
  String get voiceModelDownloading => 'Downloading';

  @override
  String get voiceModelPreparing => 'Checking and loading';

  @override
  String get voiceModelReady => 'Ready';

  @override
  String get voiceModelFailed => 'Download failed';

  @override
  String voiceModelBytes(String done, String total) {
    return '$done of $total';
  }

  @override
  String voiceModelReadyNote(String size) {
    return 'Uses $size; works offline';
  }

  @override
  String voiceModelAbsentNote(String size) {
    return 'About $size to download';
  }

  @override
  String get voiceModelWaitingNote => 'The download starts once the engine is running';

  @override
  String get voiceModelFailNetwork => 'Couldn’t reach the download source';

  @override
  String get voiceModelFailTimeout => 'The download stopped making progress';

  @override
  String get voiceModelFailCertificate => 'Secure connection failed; check the phone’s date';

  @override
  String get voiceModelFailServer => 'The download source is unavailable for now';

  @override
  String get voiceModelFailIntegrity => 'The files didn’t pass verification';

  @override
  String voiceModelFailStorage(String size) {
    return 'Not enough storage; about $size more is needed';
  }

  @override
  String get voiceModelFailEngine => 'The engine didn’t respond';

  @override
  String get voiceModelFailUnknown => 'The download didn’t finish';

  @override
  String get voiceModelDownload => 'Download';

  @override
  String get voiceModelResume => 'Resume';

  @override
  String get voiceModelRedownload => 'Re-download';

  @override
  String get voiceModelMeteredTitle => 'Download over mobile data?';

  @override
  String voiceModelMeteredBody(String size) {
    return 'The voice model is about $size and will use mobile data.';
  }

  @override
  String get voiceModelDeleteTitle => 'Delete the voice model?';

  @override
  String get voiceModelDeleteBody =>
      'Voice input will use the phone’s service. You can download the model again any time.';

  @override
  String get voiceModelDeleteFailed => 'Couldn’t delete the voice model. Try again.';

  @override
  String get voiceModelDeleteStopping => 'The download is still stopping. Delete again in a moment.';

  @override
  String voiceModelStartedToast(String size) {
    return 'Downloading the voice model · about $size';
  }

  @override
  String voiceModelResumedToast(String size) {
    return 'Resuming the voice model · about $size left';
  }

  @override
  String get voiceModelReadyToast => 'Voice input is ready';

  @override
  String voiceModelFailedToast(String reason) {
    return 'Voice model download failed: $reason';
  }

  @override
  String voiceModelNoticeDownloading(int percent) {
    return 'Downloading the voice model $percent%';
  }

  @override
  String get voiceModelNoticePreparing => 'Checking the voice model';

  @override
  String get voiceModelNoticeFailed => 'Voice model download failed. Open the app to retry.';

  @override
  String get voiceModeDeepseek => 'DeepSeek';

  @override
  String get voiceModeDeepseekHint => 'DeepSeek’s recognizer, paid by your signed-in account or API key';

  @override
  String get voiceModeCloud => 'Another cloud service';

  @override
  String get voiceModeCloudHint => 'An OpenAI-compatible transcription API, such as Whisper or SiliconFlow';

  @override
  String get voiceCloudSection => 'Cloud recognition service';

  @override
  String get voiceCloudFooter => 'Recordings are sent to this service. The key stays on this phone.';

  @override
  String get voiceCloudBaseHelper => 'Up to /v1; the app calls …/audio/transcriptions';

  @override
  String get voiceCloudModelHelper => 'For example whisper-1 or FunAudioLLM/SenseVoiceSmall';

  @override
  String get voiceScribeReadFailed => 'Could not read voice settings. Retry.';

  @override
  String get voiceScribeSavedReadFailed => 'Saved. Refresh to see the latest settings.';

  @override
  String get voiceScribeSaveUnconfirmed => 'Couldn’t confirm the save. Refresh or retry.';

  @override
  String get voiceScribeTitle => 'Voice settings';

  @override
  String get voiceScribePolishPrompt => 'Polish prompt';

  @override
  String get voiceScribeLanguage => 'Recognition language';

  @override
  String get voiceScribeRefresh => 'Refresh';

  @override
  String get voiceScribeHostChanged => 'The connection changed. Reopen to continue.';

  @override
  String get voiceScribeUnsupported => 'Voice settings aren’t available on this connection.';

  @override
  String get voiceScribePluginDefault => 'Default';

  @override
  String get voiceScribeBuiltInPrompt => 'Built-in prompt';

  @override
  String get voiceScribeProviders => 'Recognition services';

  @override
  String get voiceScribeKeySet => 'Key set';

  @override
  String get voiceScribeNoKey => 'No key';

  @override
  String get voiceScribeHotwords => 'Hotwords';

  @override
  String voiceScribeHotwordRules(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count rules', one: '1 rule');
    return '$_temp0';
  }

  @override
  String get wallpaperTitle => 'Wallpaper';

  @override
  String get wallpaperDefault => 'Default';

  @override
  String get wallpaperCustom => 'Custom';

  @override
  String get wallpaperFrame => 'Reposition';

  @override
  String get wallpaperBlur => 'Blur';

  @override
  String get wallpaperLighten => 'Lighten';

  @override
  String get wallpaperDim => 'Dim';

  @override
  String get wallpaperGuard => 'Keep text readable';

  @override
  String get wallpaperGuardHint =>
      'Off: blur and brightness follow the sliders exactly, and at 0 you get the original picture';

  @override
  String get wallpaperGuardMotionHint =>
      'While an animation plays, only text colours are adjusted; nothing is laid over the picture';

  @override
  String get wallpaperPlay => 'Play animation';

  @override
  String get wallpaperPlayHint => 'Shows the first frame when motion is reduced';

  @override
  String get wallpaperPlayVideo => 'Play video';

  @override
  String get wallpaperPlayVideoHint => 'Shows the first frame when motion is reduced or in Lightweight mode';

  @override
  String get wallpaperVolume => 'Video sound';

  @override
  String get wallpaperReplaceMedia => 'Replace picture or video';

  @override
  String get wallpaperReplace => 'Replace picture';

  @override
  String get wallpaperPreview => 'Preview';

  @override
  String get wallpaperPreviewPaused => 'Preview · Motion paused';

  @override
  String get wallpaperPreviewReducedMotion => 'Preview · First frame (reduced motion)';

  @override
  String get wallpaperPreviewLightweight => 'Preview · First frame (Lightweight mode)';

  @override
  String get wallpaperFooter =>
      'Shown on home, in chats and in the drawer. Lighten applies in light mode, Dim in dark mode. PNG, JPEG, WebP or GIF, up to 15 MB.';

  @override
  String get wallpaperFooterMedia =>
      'Shown on home, in chats and in the drawer. Lighten applies in light mode, Dim in dark mode. Pictures (PNG, JPEG, WebP or GIF) up to 15 MB, MP4 videos up to 30 MB; a video loops, with its sound off unless you turn it up.';

  @override
  String get wallpaperChanged => 'Wallpaper changed';

  @override
  String get wallpaperTooLarge => 'The picture is over 15 MB';

  @override
  String get wallpaperOverLimit => 'The file is over 30 MB';

  @override
  String get wallpaperUnsupported => 'Use a PNG, JPEG, WebP or GIF';

  @override
  String get wallpaperUnsupportedMedia => 'Use a PNG, JPEG, WebP, GIF or MP4';

  @override
  String get wallpaperUnreadable => 'Couldn’t read this picture';

  @override
  String get wallpaperUnavailable => 'Couldn’t open your photos';

  @override
  String get wallpaperBroken => 'Can’t be read';

  @override
  String get wallpaperEditorHint => 'Drag or pinch';

  @override
  String get wallpaperEditorReset => 'Reset';

  @override
  String get wallpaperSampleTitle => 'A weekend by the sea';

  @override
  String get wallpaperSampleStatus => 'Just now';

  @override
  String get wallpaperSampleQuestion => 'Is Saturday a good day for the beach?';

  @override
  String get wallpaperSampleAnswer =>
      'Yes. Saturday afternoon is sunny with a light breeze and waves under half a metre, the best day this week.';

  @override
  String get wallpaperSampleNote => 'It cools down fast in the evening, so bring a light jacket.';

  @override
  String get wallpaperSampleTool => 'Checked 3 weather sources';

  @override
  String get searchKwWallpaper =>
      'background,background image,chat background,custom background,backdrop,blur,photo,animated,gif,live wallpaper,video wallpaper,mp4,wallpaper sound';

  @override
  String get webTitle => 'DSH Web';

  @override
  String get webSshAppOnly => 'SSH tunnel links only open in the app';

  @override
  String get webRelayUnavailable => 'DSH Web isn’t available through DSH Remote. Open it on that computer.';

  @override
  String get webSshHost => 'SSH host';

  @override
  String get webLocalAppOnly => 'This phone’s link has a launch token and only opens in the app';

  @override
  String get webEngineStatus => 'Engine status';

  @override
  String get webEngineStarting => 'Starting engine';

  @override
  String get webEngineStartFailed => 'Couldn’t start the engine';

  @override
  String get webEngineNotRunning => 'Engine isn’t running';

  @override
  String get webEngineProblem => 'The engine ran into a problem';

  @override
  String get webStartingSoon => 'DSH Web will be ready in a moment';

  @override
  String get webStartToOpen => 'Start this phone’s engine to open DSH Web';

  @override
  String get webRestart => 'Restart';

  @override
  String get webStartEngine => 'Start engine';

  @override
  String get webSwitchToWeb => 'Switch to Web';

  @override
  String get webNativeFeatures => 'Native features';

  @override
  String get webSwitchToNative => 'Switch to native';

  @override
  String get webAppSettings => 'App settings';

  @override
  String get webSwitchHost => 'Switch host';

  @override
  String get webAttachmentTooLarge => 'Attachment is too large for DSH Web';

  @override
  String get webTextCopied => 'Text copied. Paste it into the input box.';

  @override
  String get webAttachmentFailed => 'Couldn’t add attachments to DSH Web';

  @override
  String get webHostUnavailable => 'DSH Web isn’t available on this host';

  @override
  String get webChatGone => 'This chat is gone';

  @override
  String get webPageClosed => 'Page closed';

  @override
  String get webChatsWorkspaces => 'Chats and workspaces';

  @override
  String get webRefresh => 'Refresh';

  @override
  String get webOpenInBrowser => 'Open in browser';

  @override
  String get webBrowserUnavailable => 'Can’t open in browser';

  @override
  String get webReopen => 'Reopen';

  @override
  String get webPageNotOpened => 'Couldn’t open the page';

  @override
  String get webCheckConnection => 'Check your network or engine status and try again';

  @override
  String get webTargetSessionMissing => 'Couldn’t find this chat in DSH Web. You’re on the home page.';

  @override
  String get webTargetNotLoaded => 'DSH Web hasn’t finished loading';

  @override
  String get webTargetSettingsMissing => 'Couldn’t find these settings. You may need to sign in or enable the plugin.';

  @override
  String get webTargetPluginMissing => 'Couldn’t find this plugin. It may be missing from this profile.';

  @override
  String get webTargetSidebarFailed => 'Couldn’t open the sidebar. Open this chat in DSH Web and try again.';

  @override
  String get webTargetCordisMissing => 'Couldn’t find the Cordis panel. The plugin may have been removed.';

  @override
  String get webTargetNewChatFailed => 'Couldn’t start a chat. You’re on the DSH Web home page.';

  @override
  String get webTargetPageFailed => 'Couldn’t open this page. You’re on the DSH Web home page.';

  @override
  String webConnectHostFirst(String name) {
    return 'Connect to “$name” to open DSH Web';
  }

  @override
  String get webTargetTabMissing => 'Couldn’t find this tab. Its plugin may be off.';

  @override
  String get workshopTitle => 'Workshop';

  @override
  String get workshopSubtitle => 'Themes, pets and companions made by others. Install the ones you like';

  @override
  String get workshopEntrySubtitle => 'Find pets and companions made by others';

  @override
  String get workshopTabBrowse => 'Browse';

  @override
  String get workshopTabMine => 'My uploads';

  @override
  String get workshopKindAll => 'All';

  @override
  String get workshopKindPet => 'Pixel pets';

  @override
  String get workshopKindCompanion => 'Companions';

  @override
  String get workshopKindTheme => 'Themes';

  @override
  String get workshopSearchHint => 'Search works, authors, or tags';

  @override
  String get workshopCategoryAll => 'All categories';

  @override
  String get workshopCategoryAi => 'AI';

  @override
  String get workshopCategoryGame => 'Games';

  @override
  String get workshopCategoryAnimal => 'Animals';

  @override
  String get workshopCategoryAnime => 'Anime';

  @override
  String get workshopCategoryDsh => 'DSH';

  @override
  String get workshopCategoryFandom => 'Fandom';

  @override
  String get workshopCategoryMinimal => 'Minimal';

  @override
  String get workshopCategoryGlass => 'Glass';

  @override
  String get workshopCategoryRetro => 'Retro';

  @override
  String get workshopCategoryOriginal => 'Original';

  @override
  String get workshopCategoryOther => 'Other';

  @override
  String get workshopResetFilters => 'Reset filters';

  @override
  String get workshopGet => 'Get';

  @override
  String get workshopRefresh => 'Refresh';

  @override
  String workshopByAuthor(String author) {
    return 'By $author';
  }

  @override
  String get workshopEmptyTitle => 'Nothing here yet';

  @override
  String get workshopEmptyMessage => 'No uploads yet — be the first to share what you made.';

  @override
  String get workshopNoMatchTitle => 'No matches';

  @override
  String get workshopNoMatchMessage => 'Try another keyword or reset your filters.';

  @override
  String get workshopUnavailableTitle => 'The Workshop can\'t be opened right now';

  @override
  String get workshopNotOpenTitle => 'The Workshop isn\'t open yet';

  @override
  String get workshopNotOpenMessage => 'This version isn\'t connected to a Workshop service.';

  @override
  String workshopShowingOlder(String when) {
    return 'Couldn’t refresh — showing cached list from $when.';
  }

  @override
  String get workshopLocalUnknown => 'Couldn’t read local installs — “Installed” badges may be outdated.';

  @override
  String get workshopStatVersion => 'Version';

  @override
  String get workshopStatSize => 'Size';

  @override
  String get workshopStatLicense => 'License';

  @override
  String get workshopStatUpdated => 'Updated';

  @override
  String get workshopAbout => 'About';

  @override
  String get workshopNoDescription => 'The author didn\'t write a description.';

  @override
  String get workshopSource => 'Source';

  @override
  String workshopMinApp(String version) {
    return 'Needs DSH Go $version or later.';
  }

  @override
  String workshopInstalledVersion(String version) {
    return 'Installed $version';
  }

  @override
  String workshopUpdateTo(String version) {
    return 'Update to $version';
  }

  @override
  String get workshopInstalledWithdrawn =>
      'The version you installed has been withdrawn. It still works; update if a newer version is listed, otherwise consider removing it.';

  @override
  String get workshopPhasePreparing => 'Getting ready…';

  @override
  String get workshopPhaseDownloading => 'Downloading';

  @override
  String get workshopPhaseVerifying => 'Verifying…';

  @override
  String get workshopPhaseCancelling => 'Cancelling…';

  @override
  String workshopProgressBytes(String received, String total) {
    return '$received / $total';
  }

  @override
  String get workshopInstallDone => 'Installed';

  @override
  String get workshopInstallDonePet => 'Installed! Switch to it on the Pets page.';

  @override
  String get workshopInstallDoneCompanion => 'Installed! Meet her in the Companion Room.';

  @override
  String get workshopInstallDoneTheme => 'Installed! Switch to it under Appearance.';

  @override
  String get workshopThemePreviewAction => 'Preview theme';

  @override
  String get workshopThemePreviewTitle => 'Theme preview';

  @override
  String get workshopThemePreviewLoading => 'Preparing preview…';

  @override
  String get workshopThemePreviewTabChat => 'Chat';

  @override
  String get workshopThemePreviewTabNew => 'New chat';

  @override
  String get workshopThemePreviewLight => 'Light';

  @override
  String get workshopThemePreviewDark => 'Dark';

  @override
  String get workshopThemePreviewApplyApp => 'Try across the app';

  @override
  String get workshopThemePreviewApplyHint => 'In-memory preview only — exiting restores your current theme.';

  @override
  String get workshopThemePreviewStop => 'Exit preview';

  @override
  String get workshopThemePreviewInstall => 'Install now';

  @override
  String get workshopThemePreviewActiveBanner => 'Previewing across the app — closes cleanly on exit';

  @override
  String get workshopInstallDoneRefreshIssue =>
      'Installed, but the list couldn\'t refresh. Open this page again to see it.';

  @override
  String get workshopInstallCancelled => 'Cancelled. Nothing on this phone was changed.';

  @override
  String get workshopInstallBusy => 'Another install or removal is still running. Try again when it finishes.';

  @override
  String get workshopReplaceTitle => 'Replace what\'s on this phone?';

  @override
  String workshopReplaceMessage(String title) {
    return 'A same-named item from outside this Workshop entry is already on this phone.\n\nContinuing replaces it with “$title” and can’t be undone.';
  }

  @override
  String get workshopReplaceConfirm => 'Replace';

  @override
  String get workshopReport => 'Report';

  @override
  String get workshopErrorNetwork => 'No connection. Try again later.';

  @override
  String get workshopErrorTimeout => 'Request timed out. Try again later.';

  @override
  String get workshopErrorServer => 'Workshop service error. Try again later.';

  @override
  String get workshopErrorRateLimited => 'Too many requests. Try again in a while.';

  @override
  String get workshopErrorBadData => 'Unexpected data from the Workshop (ignored). Try again later.';

  @override
  String get workshopErrorCatalogChanged => 'This item just changed. Refresh and look again.';

  @override
  String get workshopErrorNotFound => 'This item can\'t be found. It may have been taken down.';

  @override
  String get workshopErrorWithdrawn => 'This version has been withdrawn and can\'t be installed.';

  @override
  String get workshopErrorMinApp => 'Update the app first to install this.';

  @override
  String get workshopErrorUnsupported => 'This app version doesn’t support this item type.';

  @override
  String get workshopErrorCompanionOff => 'Companion items are turned off for now.';

  @override
  String get workshopErrorUploadOff => 'The Workshop isn\'t taking uploads right now.';

  @override
  String get workshopErrorNoSpace => 'Not enough storage on this phone. Free some up and try again.';

  @override
  String get workshopErrorStorage => 'Couldn\'t read or write files on this phone.';

  @override
  String get workshopErrorIntegrity => 'Download failed verification and was discarded. Try again.';

  @override
  String get workshopErrorDowngrade => 'A newer version is already installed — won’t downgrade.';

  @override
  String get workshopErrorRuntimeMissing =>
      'Invite a character in the Companion Room first before installing other companions.';

  @override
  String get workshopErrorReadersBusy =>
      'She’s in use. Exit the Companion Room or close the floating window, then try again.';

  @override
  String get workshopErrorInstallRecord => 'Local install record mismatch — nothing changed.';

  @override
  String get workshopErrorOtherOrigin => 'This was installed from a different Workshop.';

  @override
  String get workshopErrorSignIn => 'Sign in with GitHub first.';

  @override
  String get workshopErrorConsent => 'Allow the Workshop to verify your sign-in first.';

  @override
  String get workshopErrorAccountMismatch => 'Account type doesn’t match this Workshop. Please sign in again.';

  @override
  String get workshopErrorAccountDown => 'Couldn’t verify your identity with GitHub. Try again later.';

  @override
  String get workshopErrorPreferences => 'Couldn\'t save the record on this phone, so this step didn\'t continue.';

  @override
  String get workshopErrorBusy => 'The previous step is still running. One moment.';

  @override
  String get workshopErrorCancelled => 'Cancelled.';

  @override
  String get workshopErrorUnknownResult =>
      'It\'s unclear whether that went through. Refresh and check before trying again.';

  @override
  String get workshopErrorGeneric => 'That didn\'t work. Try again later.';

  @override
  String workshopErrorWithCode(String code) {
    return 'That didn\'t work. Try again later. ($code)';
  }

  @override
  String workshopErrorPackage(String code) {
    return 'Package contains invalid files and can’t be uploaded ($code).';
  }

  @override
  String get workshopDisclosureTitle => 'Let the Workshop confirm your GitHub identity';

  @override
  String get workshopDisclosureLead =>
      'To submit, manage uploads, or report items, the Workshop verifies your account by sending your GitHub sign-in credential to the service below to check with GitHub.';

  @override
  String get workshopDisclosureWorker => 'Workshop that receives the credential';

  @override
  String get workshopDisclosureAccount => 'Account service that confirms who you are';

  @override
  String get workshopDisclosureUse =>
      'Sent only when submitting, managing uploads, or reporting. Used solely to verify your identity with GitHub — never stored.';

  @override
  String get workshopDisclosureKept =>
      'Credentials stay on this phone along with your approval of both addresses. You’ll be asked again if either changes.';

  @override
  String get workshopDisclosureStale => 'The addresses just changed. Please confirm the ones shown now.';

  @override
  String get workshopDisclosureAccept => 'Agree and continue';

  @override
  String get workshopDisclosureDecline => 'Not now';

  @override
  String get workshopDisclosureUnsaved =>
      'Your consent counts for now, but it couldn\'t be saved on this phone. You may be asked again.';

  @override
  String get workshopSignInTitle => 'Sign in with GitHub';

  @override
  String get workshopSignInLead =>
      'The Workshop identifies authors via GitHub. This only reads your public profile (username and ID) and never touches your repos.';

  @override
  String get workshopSignInPreparing => 'Getting a code from GitHub…';

  @override
  String get workshopSignInSteps =>
      'Enter this code on GitHub\'s verification page and authorize, then come back here.';

  @override
  String get workshopSignInOpen => 'Copy and open GitHub';

  @override
  String get workshopSignInCopied => 'Code copied';

  @override
  String get workshopSignInWaiting => 'Waiting for you to authorize on GitHub…';

  @override
  String get workshopSignInExpired => 'The code expired.';

  @override
  String get workshopSignInDenied => 'You cancelled the authorization on GitHub.';

  @override
  String get workshopSignInNetwork => 'Can\'t reach GitHub. Check the connection and try again.';

  @override
  String get workshopSignInUnconfigured => 'This Workshop hasn\'t set up GitHub sign-in yet.';

  @override
  String get workshopSignInAgain => 'Get a new code';

  @override
  String workshopAccountLine(String login) {
    return 'GitHub account $login';
  }

  @override
  String get workshopAccountSignOut => 'Sign out';

  @override
  String get workshopAccountSignedOut =>
      'Signed out. To fully revoke access, remove it under Applications in GitHub settings.';

  @override
  String get workshopAccountSignOutFailed => 'Couldn\'t sign out. Try again later.';

  @override
  String get workshopInstalledEmptyTitle => 'Nothing from the Workshop yet';

  @override
  String get workshopInstalledEmptyMessage => 'Pets and companions you get in Browse show up here.';

  @override
  String get workshopInstalledEmptyAction => 'Browse';

  @override
  String get workshopInstalledLoadFailedTitle => 'Can\'t read what\'s installed';

  @override
  String get workshopInstalledLoadStale => 'Couldn\'t read this phone again. Showing the last result.';

  @override
  String get workshopInstalledCatalogStale => 'Update and withdrawal info may be out of date.';

  @override
  String get workshopInstalledCatalogUnknown => 'Update and withdrawal info isn\'t available right now.';

  @override
  String get workshopInstalledStatusUpdate => 'Update available';

  @override
  String get workshopInstalledStatusWithdrawn => 'This version was withdrawn';

  @override
  String get workshopInstalledStatusOtherOrigin => 'From a different Workshop';

  @override
  String get workshopInstalledStatusNotListed => 'Not in the Workshop right now';

  @override
  String get workshopInstalledStatusCompanionOff => 'Companion items are off for now';

  @override
  String get workshopInstalledStatusRewritten => 'Differs from the same version in the Workshop';

  @override
  String get workshopInstalledStatusRemoving => 'Uninstalling…';

  @override
  String get workshopInstalledStatusRemoveFailed => 'Couldn\'t uninstall';

  @override
  String get workshopInstalledStatusRemoved => 'Uninstalled';

  @override
  String get workshopInstalledIssueBroken => 'This pack is damaged';

  @override
  String get workshopInstalledIssueUnreadable => 'This pack can\'t be read';

  @override
  String get workshopInstalledIssueRecord => 'Install record doesn\'t match';

  @override
  String get workshopInstalledIssueOther => 'Something is wrong with this item';

  @override
  String get workshopInstalledNoteBroken => 'This pack is damaged and may not work.';

  @override
  String get workshopInstalledNoteUnreadable => 'Couldn\'t read this pack\'s files.';

  @override
  String get workshopInstalledNoteRecord => 'Its install record doesn\'t match.';

  @override
  String get workshopInstalledNoteOther => 'Something is wrong with this item, and nothing more can be read.';

  @override
  String get workshopInstalledNoteUntrusted =>
      'Its install record can\'t be trusted, so it can\'t be uninstalled from here.';

  @override
  String get workshopInstalledNoteOtherOrigin =>
      'This came from a different Workshop, so its updates can\'t be checked here.';

  @override
  String get workshopInstalledNoteNotListed =>
      'The Workshop doesn\'t list it right now. The copy on this phone isn\'t affected.';

  @override
  String get workshopInstalledNoteRewritten =>
      'The same version in the Workshop has different contents. The copy on this phone wasn\'t changed.';

  @override
  String get workshopInstalledNoteMinApp => 'The version now in the Workshop needs a newer app.';

  @override
  String get workshopInstalledNoteUnavailable => 'The version now in the Workshop can\'t be installed right now.';

  @override
  String get workshopInstalledNoteGone => 'This item is no longer on this phone.';

  @override
  String get workshopInstalledNoteUnread =>
      'The install records on this phone can\'t be read right now. This is what was there a moment ago.';

  @override
  String workshopInstalledRemoveFailed(String reason) {
    return 'Couldn\'t uninstall. $reason';
  }

  @override
  String get workshopInstalledFactKind => 'Kind';

  @override
  String get workshopInstalledFactId => 'Item ID';

  @override
  String get workshopInstalledFactOrigin => 'From';

  @override
  String get workshopInstalledFactLocalId => 'Local ID';

  @override
  String workshopInstalledRemoveTitle(String title) {
    return 'Uninstall \"$title\"?';
  }

  @override
  String get workshopInstalledRemoveMessage =>
      'This deletes the copy on this phone. To use it again, get it from the Workshop again.';

  @override
  String get workshopInstalledRemoveNoReinstall =>
      'The Workshop doesn\'t list it right now, so you may not be able to get it back.';

  @override
  String get workshopInstalledRemovedRefreshIssue =>
      'Uninstalled, but the list couldn\'t refresh. Pull down to refresh it.';

  @override
  String get workshopInstalledRemovedLocalIssue =>
      'Uninstalled, but some places didn\'t catch up. Reopen the app to bring them up to date.';

  @override
  String get workshopInstalledDismissFailure => 'Got it';

  @override
  String get workshopInstalledShareSetup => 'Share my setup';

  @override
  String get workshopInstalledShareSetupHint => 'Share installed Workshop items and plugins as one code';

  @override
  String get workshopMinePublish => 'Submit';

  @override
  String get workshopMinePublishHint => 'Shows up in Discover once approved';

  @override
  String get workshopMineCreatorStats => 'Creator stats';

  @override
  String get workshopMineCreatorWorks => 'Approved works';

  @override
  String get workshopMineCreatorDownloads => 'Total installs';

  @override
  String get workshopMineCreatorLikes => 'Total likes';

  @override
  String get workshopMineSignInTitle => 'Submissions belong to a GitHub account';

  @override
  String get workshopMineSignInMessage => 'Sign in to see what you have sent in.';

  @override
  String get workshopMineConsentTitle => 'One more step';

  @override
  String get workshopMineConsentMessage =>
      'The workshop checks who you are with your GitHub sign-in. Agree to that to see your submissions.';

  @override
  String get workshopMineConsentAction => 'See details';

  @override
  String get workshopMineEmptyTitle => 'No submissions yet';

  @override
  String get workshopMineEmptyMessage => 'Made a pet or a companion? Send it in for others to use.';

  @override
  String get workshopMineEmptyFiltered => 'Nothing with this status';

  @override
  String get workshopMineLoadFailed => 'Couldn\'t load your submissions';

  @override
  String get workshopMineStale => 'Couldn\'t get the latest. Showing what was loaded before.';

  @override
  String get workshopMineLoadMore => 'Load more';

  @override
  String get workshopMineStatusPending => 'In review';

  @override
  String get workshopMineStatusApproved => 'Approved';

  @override
  String get workshopMineStatusRejected => 'Rejected';

  @override
  String get workshopMineStatusWithdrawn => 'Withdrawn';

  @override
  String get workshopMineStatusDraft => 'Draft';

  @override
  String get workshopMineDetailTitle => 'Submission';

  @override
  String get workshopMineRefreshOne => 'Refresh this one';

  @override
  String get workshopMineAboutPending => 'Sent and waiting for review. It shows up in Discover once approved.';

  @override
  String get workshopMineAboutApproved => 'Approved. Whether it is public right now is what Discover shows.';

  @override
  String get workshopMineAboutRejected => 'Not approved.';

  @override
  String get workshopMineAboutWithdrawn => 'Withdrawn. This can\'t be undone.';

  @override
  String get workshopMineAboutDraft => 'The file hasn\'t finished uploading, so it isn\'t in review.';

  @override
  String get workshopMineReviewReason => 'Reviewer\'s note';

  @override
  String get workshopMineWithdrawReason => 'Reason for withdrawing';

  @override
  String get workshopMineWithdrawReasonHint => 'For example: wrong file, want to change it first';

  @override
  String get workshopMineCreatedAt => 'Submitted';

  @override
  String get workshopMineUpdatedAt => 'Last updated';

  @override
  String get workshopMineDetailStale => 'Couldn\'t refresh this one. Showing the status loaded before.';

  @override
  String get workshopMineAccountChanged => 'The account has changed';

  @override
  String get workshopMineAccountChangedMessage =>
      'This submission belongs to the previous account and is no longer shown.';

  @override
  String get workshopMineWithdraw => 'Withdraw';

  @override
  String get workshopMineWithdrawConfirmTitle => 'Withdraw this submission?';

  @override
  String workshopMineWithdrawConfirmMessage(String title) {
    return 'This can\'t be undone. If \"$title\" is already public, nobody will be able to download this version, and the same version number can\'t be published again.';
  }

  @override
  String get workshopMineWithdrawConfirm => 'Withdraw';

  @override
  String get workshopMineWithdrawing => 'Withdrawing…';

  @override
  String get workshopMineWithdrawDone => 'Submission withdrawn';

  @override
  String get workshopMineWithdrawUnknown =>
      'Not sure whether it was withdrawn. Check the result first; don\'t withdraw again yet.';

  @override
  String get workshopMineWithdrawQuery => 'Check result';

  @override
  String get workshopMineWithdrawStill => 'It hasn\'t been withdrawn. You can withdraw it again if you still want to.';

  @override
  String get workshopMineWithdrawReconciled => 'It is withdrawn now.';

  @override
  String get workshopMineReasonEmpty => 'Write a reason first.';

  @override
  String workshopMineReasonTooLong(String max) {
    return 'At most $max characters. This is too long.';
  }

  @override
  String get workshopMineReasonBadChars => 'It contains characters that can\'t be used. Remove them and try again.';

  @override
  String get workshopMineReasonRejected => 'This reason wasn\'t accepted. Change it and try again.';

  @override
  String workshopReportTarget(String title, String version) {
    return '$title · $version';
  }

  @override
  String get workshopReportReason => 'Reason';

  @override
  String get workshopReportReasonHint => 'What\'s wrong with it, e.g. infringement or unsuitable content';

  @override
  String get workshopReportNote =>
      'A reviewer will look at this report. Reporting doesn\'t take the item down by itself.';

  @override
  String get workshopReportSubmit => 'Send report';

  @override
  String get workshopReportSending => 'Sending…';

  @override
  String get workshopReportDone => 'Report received. A reviewer will look at it.';

  @override
  String get workshopReportSignInTitle => 'Reporting needs a GitHub account';

  @override
  String get workshopReportSignInMessage => 'Sign in to send a report.';

  @override
  String get workshopReportConsentMessage =>
      'The workshop checks who you are with your GitHub sign-in. Agree to that to report.';

  @override
  String get workshopReportUnknownTitle => 'Not sure it arrived';

  @override
  String get workshopReportUnknownMessage =>
      'The last report may or may not have been received, and there is no way to check. Sending again could create a duplicate.';

  @override
  String workshopReportUnknownOther(String id, String version) {
    return 'That report was about $id $version.';
  }

  @override
  String get workshopReportUnknownAgain => 'I understand, write it again';

  @override
  String get workshopPublishTitle => 'Submit';

  @override
  String get workshopPublishClosedTitle => 'The Workshop isn\'t taking submissions right now';

  @override
  String get workshopPublishClosedMessage => 'Your past submissions are still in My uploads.';

  @override
  String get workshopPublishSignInTitle => 'Sign in with GitHub first';

  @override
  String get workshopPublishSignInMessage => 'The Workshop uses your GitHub account to know who is submitting.';

  @override
  String get workshopPublishProfileTitle => 'Couldn\'t read your GitHub account yet';

  @override
  String get workshopPublishProfileMessage => 'We need your account info before you can submit.';

  @override
  String get workshopPublishCheckFailedTitle => 'Couldn\'t read the record of your last submission';

  @override
  String get workshopPublishCheckLocked =>
      'To avoid duplicates, read the previous record before starting a new upload.';

  @override
  String get workshopPublishWaitingPrevious => 'The previous step is still finishing.';

  @override
  String get workshopPublishChooseTitle => 'Choose what to submit';

  @override
  String get workshopPublishCompanionCurrent => 'Your current companion';

  @override
  String get workshopPublishSourcesEmptyTitle => 'Nothing on this phone to submit';

  @override
  String get workshopPublishSourcesEmptyMessage =>
      'Submit a local theme, pixel pet, or companion, or pick a ZIP directly.';

  @override
  String get workshopPublishFromFile => 'Choose a file';

  @override
  String get workshopPublishFromFileHint => 'A theme, pet, or companion ZIP; no need to import it first';

  @override
  String get workshopPublishTitleEnHelper => 'Optional; the Chinese name is used if empty';

  @override
  String get workshopPublishAuthorHelper => 'Optional; your GitHub username is used if empty';

  @override
  String get workshopPublishLicenseHelper => 'Optional — defaults to Author permission';

  @override
  String get workshopPublishSourcesIssue => 'Couldn\'t read what can be submitted from this phone.';

  @override
  String get workshopPublishThemesIssue => 'Couldn\'t read the theme packs on this phone.';

  @override
  String get workshopPublishPetsIssue => 'Couldn\'t read the pixel pets on this phone.';

  @override
  String get workshopPublishCompanionIssue => 'Couldn\'t read the companion on this phone.';

  @override
  String get workshopPublishNoCompanion =>
      'There\'s no companion on this phone yet. Invite one in the Companion room first.';

  @override
  String get workshopPublishSectionSource => 'What to submit';

  @override
  String get workshopPublishChange => 'Change';

  @override
  String get workshopPublishSectionNames => 'Name';

  @override
  String get workshopPublishTitleZh => 'Chinese name';

  @override
  String get workshopPublishTitleEn => 'English name';

  @override
  String get workshopPublishSectionInfo => 'Details';

  @override
  String get workshopPublishId => 'Item ID';

  @override
  String get workshopPublishIdHelper => 'Optional — auto-generated if blank. Lowercase letters, digits, and hyphens.';

  @override
  String get workshopPublishAuthor => 'Author';

  @override
  String get workshopPublishLicenseAuthor => 'Author permission';

  @override
  String get workshopPublishSourceLink => 'Source link';

  @override
  String get workshopPublishSourceHelper => 'Optional; your GitHub page is used if empty. Starts with https://';

  @override
  String get workshopPublishSectionAbout => 'About (optional)';

  @override
  String get workshopPublishCategory => 'Category';

  @override
  String get workshopPublishCategoryHelper => 'Optional — helps people browse by category';

  @override
  String get workshopPublishTags => 'Tags';

  @override
  String get workshopPublishTagsHelper => 'Separate with commas, up to 8';

  @override
  String get workshopPublishRecommendedTags => 'Suggested tags';

  @override
  String get workshopPublishNext => 'Next';

  @override
  String get workshopPublishPreparing => 'Packing…';

  @override
  String get workshopPublishBadTitle => 'Enter a name, up to 120 characters';

  @override
  String get workshopPublishBadId => 'Lowercase letters, digits and hyphens only, up to 40 characters';

  @override
  String get workshopPublishBadVersion => 'Write a version like 1.0.0';

  @override
  String get workshopPublishBadAuthor => 'Enter an author, up to 256 characters';

  @override
  String get workshopPublishBadLicense => 'Choose a license';

  @override
  String get workshopPublishBadSource => 'Enter a link starting with https://';

  @override
  String get workshopPublishBadDescription => 'Up to 512 characters';

  @override
  String get workshopPublishBadCategory => 'Choose a valid category';

  @override
  String get workshopPublishBadTags => 'Up to 8 tags of 32 characters each, with no repeats';

  @override
  String get workshopPublishBadRights => 'Confirm that you have the right to share this first';

  @override
  String get workshopPublishFiles => 'Files in the package';

  @override
  String get workshopPublishEdit => 'Edit details';

  @override
  String get workshopPublishRights => 'I confirm I have the right to share this';

  @override
  String get workshopPublishReviewNote => 'Submissions are reviewed first and appear publicly once approved.';

  @override
  String get workshopPublishSubmit => 'Submit';

  @override
  String get workshopPublishPhaseWorking => 'Working…';

  @override
  String get workshopPublishPhaseUploading => 'Uploading';

  @override
  String get workshopPublishPhaseWaiting => 'All sent. Waiting for the Workshop…';

  @override
  String get workshopPublishStay => 'Leaving this page won\'t interrupt it.';

  @override
  String get workshopPublishDoneTitle => 'Sent to the Workshop, waiting for review';

  @override
  String get workshopPublishDoneMessage => 'Follow it under My uploads.';

  @override
  String get workshopPublishBackToMine => 'Back to My uploads';

  @override
  String get workshopPublishApprovedTitle => 'This submission has been approved';

  @override
  String get workshopPublishApprovedMessage => 'Check Browse to see if it’s live.';

  @override
  String get workshopPublishRejectedTitle => 'This submission wasn\'t approved';

  @override
  String get workshopPublishWithdrawnTitle => 'This submission was withdrawn';

  @override
  String workshopPublishReason(String reason) {
    return 'Reason: $reason';
  }

  @override
  String get workshopPublishAgain => 'Submit again';

  @override
  String get workshopPublishAgainMessage => 'Edit and submit again.';

  @override
  String get workshopPublishRecordKept => 'The result is confirmed, but the record on this phone couldn\'t be cleared.';

  @override
  String get workshopPublishLeftovers => 'Couldn’t clean up local temp files.';

  @override
  String get workshopPublishPendingTitle => 'One submission isn\'t finished';

  @override
  String get workshopPublishPendingMessage =>
      'Last upload didn’t finish. Continuing resumes the same submission without duplicates.';

  @override
  String get workshopPublishPendingLocked =>
      'Details are locked for now and can’t be edited or replaced. Continue once the issue is resolved.';

  @override
  String get workshopPublishPendingUnsent =>
      'Not sent yet. Continue once resolved, or go back to edit details or pick another item.';

  @override
  String get workshopPublishEditUnsent => 'Go back and edit';

  @override
  String get workshopPublishUnknownTitle => 'Not sure whether it was sent';

  @override
  String get workshopPublishUnknownMessage =>
      'No response from the Workshop, so the status is unknown.\n\n“Check result” queries this same submission: if received, it won’t duplicate; if not, it resumes.';

  @override
  String get workshopPublishContinue => 'Continue';

  @override
  String get workshopPublishCheckResult => 'Check result';

  @override
  String get workshopPublishCheckAgain => 'Check again';

  @override
  String get workshopPublishErrorInvalid => 'A few details need fixing.';

  @override
  String get workshopPublishErrorMismatch => 'Package doesn’t match your details. Try again.';

  @override
  String get workshopPublishErrorPending => 'Finish your pending submission first.';

  @override
  String get workshopPublishErrorTooLarge => 'Package exceeds the Workshop size limit.';

  @override
  String get workshopPublishErrorMetadata => 'Details didn’t pass Workshop checks. Edit and try again.';

  @override
  String get workshopPublishErrorNotReady => 'Not ready yet. Try again in a moment.';

  @override
  String get workshopPublishErrorAgain => 'It can\'t be submitted again right now.';

  @override
  String get workshopPublishSectionPreview => 'Preview';

  @override
  String get workshopPublishPreviewSwitch => 'Show a preview in the Workshop';

  @override
  String get workshopPublishPreviewIdle => 'The first frame of the idle animation';

  @override
  String get workshopPublishSectionCover => 'Cover (optional)';

  @override
  String get workshopPublishCoverPick => 'Choose a cover';

  @override
  String get workshopPublishCoverHelper =>
      'Supports JPEG, PNG, WebP and more, resized before upload. Without one, the first letter of the name is shown.';

  @override
  String get workshopPublishCoverGenerating => 'Generating a cover. You can also choose your own.';

  @override
  String get workshopPublishCoverChosen => 'Submission cover';

  @override
  String get workshopPublishCoverReplace => 'Replace';

  @override
  String get workshopPublishCoverRemove => 'Remove';

  @override
  String get workshopPublishCoverBadSize => 'This image is empty or larger than 32 MB. Try another.';

  @override
  String get workshopPublishCoverBadPng => 'This image is damaged or in an unsupported format. Try another.';

  @override
  String get workshopPublishCoverBadDimensions => 'This image has too many pixels. Shrink it and choose again.';

  @override
  String get workshopPublishCoverUnreadable => 'Couldn\'t read this image. Try another.';

  @override
  String get workshopPublishReviewPreviewIdle => 'First idle frame';

  @override
  String get workshopPublishReviewPreviewNone => 'No preview';

  @override
  String get workshopPublishErrorPreviewPet =>
      'This pet\'s frame is larger than 512 px, so it can\'t have a preview. Turn the preview off to submit as usual.';

  @override
  String get workshopPublishErrorPreviewConflict =>
      'This companion pack already has a preview.png. Remove the cover to submit as usual.';

  @override
  String get workshopPublishErrorPreviewMissing => 'Preview image not found. Pick it again or submit without one.';

  @override
  String get workshopPublishErrorPreviewUnsupported =>
      'This Workshop isn\'t taking previews right now. Submit without one as usual.';

  @override
  String get workshopPublishLetGo => 'Let go of this record';

  @override
  String get workshopPublishLetGoTitle => 'Let go of this phone\'s record?';

  @override
  String workshopPublishLetGoAccount(String worker) {
    return 'Removes only this phone’s pending record for this GitHub account on $worker.';
  }

  @override
  String workshopPublishLetGoAll(String worker) {
    return 'Local submission records can’t be read. Letting go clears pending records for all accounts on this phone, not just this GitHub account on $worker.';
  }

  @override
  String get workshopPublishLetGoFacts =>
      'The Workshop isn’t notified to cancel: if received, it stays in My uploads; if not, you’ll need to resubmit (which would create a duplicate if it did arrive).';

  @override
  String get workshopPublishLetGoFactsKnown =>
      'The Workshop isn’t notified to cancel — the result stays unchanged and it remains in My uploads.';

  @override
  String get workshopPublishLetGoConfirm => 'Let go';

  @override
  String get workshopPublishLetGoDone => 'This phone\'s record was let go';

  @override
  String get workshopPublishLetGoStale => 'The record just changed. Tap again to confirm it anew.';

  @override
  String get workshopPublishLetGoUnsupported => 'This version can\'t let go of the record here.';

  @override
  String get workspaceRecoveryTitle => 'Workspace index recovery';

  @override
  String get workspaceRecoveryEnable => 'Use a recovery workspace index';

  @override
  String get workspaceRecoveryDisable => 'Use the original index again';

  @override
  String get workspaceRecoveryHint =>
      'Local only: switch to a separate recovery index if the main workspace index breaks.';

  @override
  String get workspaceRecoveryActive => 'Using the recovery index (both original and recovery indexes are kept).';

  @override
  String get workspaceRecoveryWorking => 'Working…';

  @override
  String get workspaceRecoveryEnableBody =>
      'Restarts the local engine on a separate recovery index. Your original index, chats, plugins, and credentials stay untouched.\n\nFirst run rebuilds the list from existing folders: old names, order, and archives aren’t carried over, and empty or missing folders may not appear. Local groups and pins are kept.\n\nNote: this works around the fault without repairing the original index.';

  @override
  String get workspaceRecoveryDisableBody =>
      'Restarts the local engine on the original index; the earlier fault may return.\n\nThe recovery index and chats created during recovery are kept, but the two indexes don’t sync. New chats may not appear in the original index; you can switch back anytime.';

  @override
  String get workspaceRecoveryEnableStart => 'Enable and restart';

  @override
  String get workspaceRecoveryDisableStart => 'Use original and restart';

  @override
  String get workspaceRecoveryUnavailable =>
      'Index recovery isn’t supported in this version. Check the local engine or update the app.';

  @override
  String get workspaceRecoveryRestartIncomplete =>
      'Mode switched, but the engine hasn’t finished stopping yet. Wait for it to stop, then start it again.';

  @override
  String get workspaceRecoverySaveFailed =>
      'Couldn’t save index mode; engine wasn’t restarted. Check engine status and logs.';

  @override
  String get workspaceRecoveryFailed =>
      'Operation didn’t finish. Check engine status and logs; this page reflects the active mode.';
}
