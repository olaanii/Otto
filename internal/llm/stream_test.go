package llm

import (
	"strings"
	"testing"
)

func TestCompletionStream(t *testing.T) {
	for _, tc := range []struct {
		name, data string
		complete   bool
	}{
		{"claude", "data: {\"delta\":{\"text\":\"東京\"}}\n\ndata: {\"type\":\"message_stop\"}\n", true},
		{"openai", "data: {\"choices\":[{\"delta\":{\"content\":\"東京\"}}]}\n\ndata: [DONE]\n", true},
		{"gemini", "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"private\",\"thought\":true},{\"text\":\"東京\"}]},\"finishReason\":\"STOP\"}]}\n", true},
		{"interrupted", "data: {\"delta\":{\"text\":\"東京\"}}\n", false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var got string
			response, err := readCompletionStream(strings.NewReader(tc.data), tc.name, "test", func(s string) error { got += s; return nil })
			if got != "東京" || (err == nil) != tc.complete || tc.complete && response.Content != got {
				t.Fatalf("text %q, reply %+v, err %v", got, response, err)
			}
		})
	}
}
