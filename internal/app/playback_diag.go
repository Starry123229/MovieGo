package app

import (
	"strings"
	"sync"
	"time"
)

// playbackDiagnostics collects libmpv log output for one play attempt, so a
// failed playback can show the actual demuxer/stream errors instead of a bare
// mpv error code such as "unrecognized file format (-17)".
type playbackDiagnostics struct {
	mu      sync.Mutex
	lines   []diagLine
	dropped int
}

type diagLine struct {
	at     time.Time
	level  string
	prefix string
	text   string
}

const (
	diagKeepLines = 300
	diagShowLines = 10
	diagLineWidth = 200
)

// note records one libmpv log line. It runs on the player's log goroutine and
// is safe for concurrent use.
func (d *playbackDiagnostics) note(level, prefix, text string) {
	text = strings.TrimRight(text, "\r\n")
	if text == "" {
		return
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	d.lines = append(d.lines, diagLine{at: time.Now(), level: level, prefix: prefix, text: text})
	if len(d.lines) > diagKeepLines {
		d.lines = d.lines[len(d.lines)-diagKeepLines:]
		d.dropped++
	}
}

// reset clears the buffer before a new play attempt.
func (d *playbackDiagnostics) reset() {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.lines = nil
	d.dropped = 0
}

// diagRelevant reports whether a log line likely explains a playback failure.
func diagRelevant(level, prefix, text string) bool {
	if level == "error" || level == "fatal" {
		return true
	}
	switch prefix {
	case "demux", "demux_open", "lavf", "stream", "cplayer", "http", "ytdl", "ffmpeg/demux_open":
		return true
	}
	lower := strings.ToLower(text)
	for _, key := range []string{
		"http", "403", "404", "410", "timed out", "timeout", "connection",
		"unrecognized", "invalid data", "failed", "denied", "forbidden",
		"tls", "ssl", "certificate", "redirect", "nothing to play",
	} {
		if strings.Contains(lower, key) {
			return true
		}
	}
	return false
}

// snapshot returns a copy of the buffered lines and how many older lines were
// dropped by the ring buffer.
func (d *playbackDiagnostics) snapshot() (lines []diagLine, dropped int) {
	d.mu.Lock()
	defer d.mu.Unlock()
	out := make([]diagLine, len(d.lines))
	copy(out, d.lines)
	return out, d.dropped
}

// summaryLines picks the newest relevant log lines, falling back to the raw
// tail when nothing matched, and trims each line for display.
func (d *playbackDiagnostics) summaryLines(max, width int) []string {
	lines, dropped := d.snapshot()
	picked := make([]diagLine, 0, len(lines))
	for _, line := range lines {
		if diagRelevant(line.level, line.prefix, line.text) {
			picked = append(picked, line)
		}
	}
	if len(picked) == 0 {
		if len(lines) > max {
			lines = lines[len(lines)-max:]
		}
		picked = append(picked, lines...)
	}
	if len(picked) > max {
		picked = picked[len(picked)-max:]
	}
	if len(picked) == 0 {
		return nil
	}
	out := make([]string, 0, len(picked))
	for _, line := range picked {
		text := line.text
		if len(text) > width {
			text = text[:width] + "…"
		}
		out = append(out, line.at.Format("15:04:05")+" ["+line.prefix+"] "+text)
	}
	if dropped > 0 {
		out = append(out, T("（更早日志已省略）"))
	}
	return out
}

// detailFor renders the diagnostic text shown under the failure headline and
// copied to the clipboard: the raw error, stream properties and the log tail.
func (d *playbackDiagnostics) detailFor(raw string, props []string) string {
	var b strings.Builder
	b.WriteString(T("错误：") + raw + "\n")
	for _, prop := range props {
		b.WriteString(prop + "\n")
	}
	summary := d.summaryLines(diagShowLines, diagLineWidth)
	if len(summary) > 0 {
		b.WriteString(T("mpv 日志（最近）：") + "\n")
		for _, line := range summary {
			b.WriteString(line + "\n")
		}
	} else {
		b.WriteString(T("mpv 日志（最近）：") + T("（无）") + "\n")
	}
	return strings.TrimRight(b.String(), "\n")
}

// friendlyPlaybackError maps a raw mpv failure to a short explanation; unknown
// errors keep the original text.
func friendlyPlaybackError(raw string) string {
	lower := strings.ToLower(raw)
	switch {
	case strings.Contains(lower, "unrecognized file format") || strings.Contains(raw, "(-17)"):
		return T("无法识别的媒体格式：服务器返回的内容不是视频流。常见原因：链接已过期、防盗链校验失败（缺 Referer/UA）或返回了错误页面")
	case strings.Contains(lower, "403") || strings.Contains(lower, "forbidden"):
		return T("服务器拒绝访问（403）：防盗链校验失败，通常需要正确的 Referer/UA 或链接已过期")
	case strings.Contains(lower, "404") || strings.Contains(lower, "not found"):
		return T("资源不存在（404）：文件已删除或链接失效")
	case strings.Contains(lower, "timed out") || strings.Contains(lower, "timeout"):
		return T("网络超时：服务器无响应或连接太慢")
	case strings.Contains(lower, "connection refused") || strings.Contains(lower, "connection reset"):
		return T("连接失败：服务器拒绝连接或网络中断")
	case strings.Contains(lower, "tls") || strings.Contains(lower, "ssl") || strings.Contains(lower, "certificate"):
		return T("HTTPS 证书校验失败：证书过期或无效")
	case strings.Contains(raw, "(-16)"):
		return T("没有可播放的内容：流中缺少视频/音频数据")
	case strings.Contains(raw, "(-14)"):
		return T("音频设备初始化失败")
	case strings.Contains(raw, "(-15)"):
		return T("视频输出初始化失败")
	}
	return T("播放出错：") + raw
}

// playDiagProps snapshots stream properties at failure time, best effort.
func (a *App) playDiagProps() []string {
	p := a.player.Get()
	if p == nil {
		return nil
	}
	var lines []string
	for _, name := range [...]string{"stream-open-filename", "file-format", "file-size"} {
		if v, err := p.GetPropertyString(name); err == nil && v != "" {
			lines = append(lines, name+" = "+v)
		}
	}
	return lines
}

// setPlayError shows a playback failure: a short headline plus the captured
// mpv diagnostics in the detail area.
func (a *App) setPlayError(raw string) {
	if raw == "" {
		return
	}
	props := a.playDiagProps()
	a.playerErr.Set(friendlyPlaybackError(raw))
	a.playerErrDetail.Set(a.playDiag.detailFor(raw, props))
}
