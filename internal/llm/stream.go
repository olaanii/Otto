package llm

import (
	"bufio"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strings"
)

// Only opt in when a caller can consume incremental text. Some compatible
// endpoints return a normal JSON completion even when streaming is requested.
func isEventStream(resp *http.Response, req CompletionRequest) bool {
	return req.OnDelta != nil && resp.StatusCode == http.StatusOK && strings.HasPrefix(resp.Header.Get("Content-Type"), "text/event-stream")
}

func readCompletionStream(body io.Reader, provider, model string, emit func(string) error) (*CompletionResponse, error) {
	scanner := bufio.NewScanner(body)
	scanner.Buffer(make([]byte, 4096), 2<<20)
	var reply strings.Builder
	finished := false
	for scanner.Scan() {
		data, ok := strings.CutPrefix(scanner.Text(), "data:")
		if !ok {
			continue
		}
		data = strings.TrimSpace(data)
		if data == "[DONE]" {
			finished = true
			break
		}
		var event struct {
			Type    string
			Error   json.RawMessage
			Delta   struct{ Text string }
			Choices []struct {
				Delta  struct{ Content string }
				Index  int
				Finish string `json:"finish_reason"`
			}
			Candidates []struct {
				Content struct {
					Parts []struct {
						Text    string
						Thought bool
					}
				}
				FinishReason string
			}
		}
		if err := json.Unmarshal([]byte(data), &event); err != nil {
			return nil, err
		}
		if event.Type == "error" || len(event.Error) > 0 && string(event.Error) != "null" {
			return nil, errors.New("provider stream failed")
		}
		text := event.Delta.Text
		if event.Type == "message_stop" {
			finished = true
			break
		}
		for _, c := range event.Choices {
			if c.Index == 0 {
				text += c.Delta.Content
				if c.Finish != "" {
					finished = true
				}
			}
		}
		if len(event.Candidates) > 0 {
			c := event.Candidates[0]
			for _, part := range c.Content.Parts {
				if !part.Thought {
					text += part.Text
				}
			}
			if c.FinishReason != "" {
				finished = true
			}
		}
		if text != "" {
			if err := emit(text); err != nil {
				return nil, err
			}
			reply.WriteString(text)
		}
	}
	if err := scanner.Err(); err != nil {
		return nil, err
	}
	if !finished {
		return nil, io.ErrUnexpectedEOF
	}
	return &CompletionResponse{Provider: provider, Model: model, Content: reply.String()}, nil
}
