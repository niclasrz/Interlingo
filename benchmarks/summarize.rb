# Summarizes generated Mandarin replay data only. No app logs are read.
require 'json'
dir = ARGV.fetch(0)
lines = File.readlines(File.join(dir, 'soak.log'), encoding: 'UTF-8')
info = IO.popen(['afinfo', '.local/zh.wav'], &:read)
bytes = info[/audio bytes: (\d+)/, 1].to_i
offset = info[/audio data file offset: (\d+)/, 1].to_i
audio = File.binread('.local/zh.wav', bytes, offset).unpack('s<*')
period = ((audio.length + 72000)/480)*10
onset = audio.index { |x| x.abs > 327 }.to_f/48
endpoint = audio.rindex { |x| x.abs > 327 }.to_f/48
partials, finals, subs, costs, first, errors = [], [], [], [], nil, []
reference = '你好请问明天下午三点可以开会吗'
def distance(first, second)
  row = (0..second.size).to_a
  first.each_char.with_index do |a, i|
    old = row
    row = [i+1]
    second.each_char.with_index do |b, j|
      row << [old[j]+(a==b ? 0 : 1), old[j+1]+1, row[j]+1].min
    end
  end
  row.last
end
lines.each do |line|
  next unless line.valid_encoding?
  kind, time, _, field, *rest = line.split
  case kind
  when 'partial' then first ||= time.to_i
  when 'FINAL'
    base = finals.size*period
    partials << first-base-onset if first
    first = nil
    finals << time.to_i-base-endpoint
    normalized = rest.join.gsub(/3:00|３：００|3点|三时/, '三点').gsub(/[[:space:][:punct:]]/, '')
    errors << distance(reference, normalized)
  when 'SUB'
    subs << time.to_i-subs.size*period-endpoint
    costs << field.to_i
  end
end
def summary(values)
  return nil if values.empty?
  v = values.sort
  quantile = ->(q) { v[(v.length*q).ceil-1].round(2) }
  {count:v.length, p50:quantile.call(0.50), p95:quantile.call(0.95), max:v.last.round(2)}
end
samples = File.readlines(File.join(dir, 'soak.stats')).map do |line|
  parts = line.split
  [parts[1].to_f,parts[2].to_f/1024] if parts.first&.match?(/^\d+:/)
end
samples.compact!
puts JSON.pretty_generate({period_ms:period, onset_ms:onset.round(2), end_ms:endpoint.round(2),
  first_partial_ms:summary(partials), final_asr_after_endpoint_ms:summary(finals),
  final_subtitle_after_endpoint_ms:summary(subs), translation_ms:summary(costs),
  early_ms:summary(subs.first(30)), late_ms:summary(subs.last(30)),
  character_edits:errors.sum,reference_characters:errors.length*reference.length,
  sampled_cpu_percent:summary(samples.map(&:first)),sampled_rss_mib:summary(samples.map(&:last)),
  summary:lines.grep(/^finals/).last&.strip})
