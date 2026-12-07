// Pure-Dart run-activity model shared by chat run info (`ui/chat/run_info.dart`)
// and pet state signals (`pets/pet_signals.dart`).

enum ActivityKind {
  /// 正在停止本轮。
  stopping,

  /// 请求发出去了,还没有一个字回来(或两步之间)。
  waiting,

  /// 推理在流。
  thinking,

  /// 回复正文在流。
  writing,

  /// 工具在跑(或模型正在写它的参数)。
  tool,

  /// 等你确认。
  approval,

  /// 等你回答。
  question,

  /// 服务方让重试,正在退避。
  retry,

  /// 正在压缩上下文。
  compaction,
}

/// 刚结束、紧挨着当前这次模型请求的那个工具(彩蛋看它)。
typedef AfterTool = ({String name, String? command, bool failed});

/// 输入条上方活动条的内容。值相等即不必重建。
class RunActivity {
  const RunActivity({
    required this.kind,
    required this.title,
    this.detail = '',
    this.detailIsCode = false,
    this.toolName,
    this.since,
    this.skew = Duration.zero,
    this.todoDone = 0,
    this.todoTotal = 0,
    this.turnStart,
    this.narration,
    this.firstStep = false,
    this.after,
    this.toolsDone = 0,
    this.rateLimited = false,
  });

  final ActivityKind kind;
  final String title;
  final String detail;
  final bool detailIsCode;
  final String? toolName;

  /// 这件事从什么时候开始(Host 时间);不知道时为 null。
  final DateTime? since;
  final Duration skew;
  final int todoDone;
  final int todoTotal;

  /// 这一轮从什么时候开始(Host 时间);胶囊上的计时和文案种子都看它。
  final DateTime? turnStart;

  /// 模型这一轮写的最新一行 `⏵ 在做什么`(见 `extractNarration`)。
  final String? narration;

  /// 这是一轮里的第一次模型请求(节日、周末、稀有彩蛋只在这里出)。
  final bool firstStep;

  /// 紧挨着这次模型请求之前结束的工具。
  final AfterTool? after;

  /// 这一轮已经跑完的工具数。
  final int toolsDone;

  /// 重试是因为限流(429 / rate limit)。
  final bool rateLimited;

  bool get waiting => kind == ActivityKind.approval || kind == ActivityKind.question;

  /// 模型在出字或准备出字(鲸尾可能在游)。
  bool get modelPhase => kind == ActivityKind.waiting || kind == ActivityKind.thinking || kind == ActivityKind.writing;

  @override
  bool operator ==(Object other) =>
      other is RunActivity &&
      other.kind == kind &&
      other.title == title &&
      other.detail == detail &&
      other.detailIsCode == detailIsCode &&
      other.toolName == toolName &&
      other.since == since &&
      other.skew == skew &&
      other.todoDone == todoDone &&
      other.todoTotal == todoTotal &&
      other.turnStart == turnStart &&
      other.narration == narration &&
      other.firstStep == firstStep &&
      other.after == after &&
      other.toolsDone == toolsDone &&
      other.rateLimited == rateLimited;

  @override
  int get hashCode => Object.hash(
    kind,
    title,
    detail,
    detailIsCode,
    toolName,
    since,
    skew,
    todoDone,
    todoTotal,
    turnStart,
    narration,
    firstStep,
    after,
    toolsDone,
    rateLimited,
  );
}
