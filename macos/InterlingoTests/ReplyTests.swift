import AppKit
import Testing

@testable import Interlingo

private func sample(
  _ source: String, _ translation: String = "", lane: Lane = .remote,
  final: Bool = true, run: UUID = UUID(), segment: UInt64 = 1
) -> Line {
  Line(
    id: .init(run: run, segment: segment), lane: lane, text: translation, source: source,
    final: final, date: .now, mandarin: true, pinyin: nil, confidence: 1)
}

@Test func incomingTurnsOnly() throws {
  var options = Options()
  let run = UUID()
  let first = sample("你好", run: run)
  let latest = sample("你好吗？", run: run, segment: 2)
  let draft = sample("还没说完", final: false)
  let mine = sample("你好", lane: .local)
  #expect(ReplyRequest(lines: [draft], options: options) == nil)
  #expect(ReplyRequest(lines: [], options: options) == nil)
  options.local = true
  let lines = [first, latest, draft, mine]
  let request = try #require(ReplyRequest(lines: lines, options: options))
  #expect(request.id == latest.id)
  #expect(request.previous == first.source)
  #expect(request.allowModel)
  #expect(ReplyRequest(lines: [mine], options: options) == nil)
  #expect(ReplyRequest(lines: [first, sample("谢谢")], options: options)?.previous == "")
  options.remote = false
  options.context = true
  let mic = try #require(ReplyRequest(lines: lines, options: options))
  #expect(mic.id == mine.id)
  #expect(!mic.allowModel)
}

@Test func speechFormatsAndFallback() async throws {
  var options = Options()
  options.context = true
  let meeting = try #require(ReplyRequest(lines: [sample("你好，请问明天下午可以开会吗？")], options: options))
  let replies = try await ReplyGenerator.suggestions(for: meeting)
  #expect(replies.count == 3)
  #expect(replies[0].text(.characters) == "可以，没问题。")
  #expect(replies[0].text(.pinyin) == "Kěyǐ, méi wèntí.")
  #expect(replies[0].text(.both) == "可以，没问题。\nKěyǐ, méi wèntí.")
  for input in ["Thank you!", "Vielen Dank!", "谢谢你。", "Thanks"] {
    let matches = try #require(ReplyGenerator.familiarReplies(input, ""))
    #expect(matches.count == 3)
    #expect(matches.first?.characters == "不客气！")
  }
  #expect(ReplyGenerator.familiarReplies("This is interesting", "") == nil)
  let other = try #require(ReplyRequest(lines: [sample("Something else")], options: options))
  #expect(try await ReplyGenerator.suggestions(for: other) == ReplyGenerator.clarifications)
  #expect(ReplyGenerator.validated("hello", "Hello") == nil)
  #expect(ReplyGenerator.validated("？？", "What?") == nil)
  #expect(ReplyGenerator.validated("你好", "") == nil)
  #expect(ReplyGenerator.validated("你好！", "Hello!")?.pinyin == "nǐhǎo!")
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["INTERLINGO_REPLY_MODEL"] == "1"))
func localReplyModel() async throws {
  let request = try #require(
    ReplyRequest(
      lines: [sample("我昨天去爬山了，风景特别好。", "I went hiking yesterday. The view was amazing.")],
      options: Options()))
  let start = ContinuousClock.now
  let replies = try await ReplyGenerator.generate(request)
  #expect(replies.count == 3)
  print("Generated hiking fixture replies in", ContinuousClock.now - start, replies)
}

@MainActor @Test func replyClipboard() throws {
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  let reply = try #require(ReplyGenerator.clarifications.first)
  for format in ReplyFormat.allCases {
    #expect(reply.copy(format, to: board))
    #expect(board.string(forType: .string) == reply.text(format))
    #expect(board.string(forType: .string)?.contains(reply.meaning) == false)
  }
}

@Test func cancelledReplyWork() async throws {
  let input = try #require(ReplyRequest(lines: [sample("谢谢")], options: Options()))
  let task = Task {
    withUnsafeCurrentTask { $0?.cancel() }
    return try await ReplyGenerator.suggestions(for: input)
  }
  await #expect(throws: CancellationError.self) { try await task.value }
}

@Test func wordReadings() {
  let hiking = Reply("你觉得风景最美的地方在哪里？", "Where was the best view?")
  #expect(hiking.pinyin == "nǐ juéde fēngjǐng zuì měi de dìfāng zài nǎlǐ?")
  #expect(Reply("你喜欢听音乐吗？", "Do you like music?").pinyin.contains("yīnyuè"))
  #expect(Reply("银行", "bank").pinyin == "yínháng")
  #expect(Reply("旅行", "travel").pinyin == "lǚxíng")
  #expect(Reply("你还好吗？", "Are you OK?").pinyin.contains("hái"))
  #expect(Reply("太棒了，风景真美。", "Great, what a view.").pinyin == "tài bàng le, fēngjǐng zhēn měi.")
}
