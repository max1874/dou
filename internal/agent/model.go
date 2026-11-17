package agent

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"strings"
	"time"
)

type message struct {
	Role       string     `json:"role"`
	Content    string     `json:"content,omitempty"`
	ToolCalls  []toolCall `json:"tool_calls,omitempty"`
	ToolCallID string     `json:"tool_call_id,omitempty"`
}

type toolCall struct {
	ID       string   `json:"id"`
	Type     string   `json:"type"`
	Function function `json:"function"`
}

type function struct {
	Name      string `json:"name"`
	Arguments string `json:"arguments"`
}

type tool struct {
	Type     string         `json:"type"`
	Function toolDefinition `json:"function"`
}

type toolDefinition struct {
	Name        string          `json:"name"`
	Description string          `json:"description"`
	Parameters  json.RawMessage `json:"parameters"`
}

type Model struct {
	endpoint string
	name     string
	key      string
	deepseek bool
	client   *http.Client
}

func NewModel(base, name, key string) (*Model, error) {
	if base == "" {
		base = "https://api.deepseek.com"
	}
	u, err := url.Parse(base)
	if err != nil || u.Hostname() == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" {
		return nil, fmt.Errorf("PERSONAL_AGENT_BASE_URL must be an API base URL without credentials, query or fragment")
	}
	host := u.Hostname()
	local := host == "localhost" || host == "127.0.0.1" || host == "::1"
	if u.Scheme != "https" && !(local && u.Scheme == "http") {
		return nil, fmt.Errorf("the model endpoint must use HTTPS or be on localhost")
	}
	deepseek := strings.EqualFold(host, "api.deepseek.com")
	if name == "" && deepseek {
		name = "deepseek-flash"
	}
	if name == "" {
		return nil, fmt.Errorf("set PERSONAL_AGENT_MODEL for your model endpoint")
	}
	if key == "" && !local {
		return nil, fmt.Errorf("set PERSONAL_AGENT_API_KEY or select a local model endpoint")
	}
	return &Model{
		endpoint: strings.TrimRight(u.String(), "/") + "/chat/completions",
		name:     name,
		key:      key,
		deepseek: deepseek,
		client: &http.Client{
			Timeout:       90 * time.Second,
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
		},
	}, nil
}

func (m *Model) complete(ctx context.Context, messages []message, emit func(string)) (message, error) {
	data := struct {
		Model     string          `json:"model"`
		Messages  []message       `json:"messages"`
		Tools     []tool          `json:"tools"`
		Stream    bool            `json:"stream"`
		MaxTokens int             `json:"max_tokens"`
		Thinking  json.RawMessage `json:"thinking,omitempty"`
	}{Model: m.name, Messages: messages, Tools: []tool{noteTool}, Stream: true, MaxTokens: 1200}
	if m.deepseek {
		data.Thinking = json.RawMessage(`{"type":"disabled"}`)
	}
	b, err := json.Marshal(data)
	if err != nil {
		return message{}, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, m.endpoint, bytes.NewReader(b))
	if err != nil {
		return message{}, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "text/event-stream")
	if m.key != "" {
		req.Header.Set("Authorization", "Bearer "+m.key)
	}
	res, err := m.client.Do(req)
	if err != nil {
		return message{}, err
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return message{}, fmt.Errorf("model endpoint returned HTTP %d", res.StatusCode)
	}

	stream := bufio.NewScanner(res.Body)
	stream.Buffer(make([]byte, 4096), 1<<20)
	reply := message{Role: "assistant"}
	var body strings.Builder
	finish := ""
	for stream.Scan() {
		raw, ok := strings.CutPrefix(stream.Text(), "data:")
		if !ok {
			continue
		}
		raw = strings.TrimSpace(raw)
		if raw == "[DONE]" {
			break
		}
		var chunk struct {
			Error   json.RawMessage `json:"error"`
			Choices []struct {
				Finish string `json:"finish_reason"`
				Delta  struct {
					Content string `json:"content"`
					Calls   []struct {
						Index int `json:"index"`
						toolCall
					} `json:"tool_calls"`
				} `json:"delta"`
			} `json:"choices"`
		}
		if err := json.Unmarshal([]byte(raw), &chunk); err != nil {
			return message{}, fmt.Errorf("invalid model stream: %w", err)
		}
		if len(chunk.Error) > 0 && string(chunk.Error) != "null" {
			return message{}, fmt.Errorf("model endpoint reported an error during the reply")
		}
		if len(chunk.Choices) == 0 {
			continue
		}
		choice := chunk.Choices[0]
		if choice.Finish != "" {
			finish = choice.Finish
		}
		if text := choice.Delta.Content; text != "" {
			body.WriteString(text)
			emit(text)
		}
		for _, delta := range choice.Delta.Calls {
			if delta.Index < 0 || delta.Index >= 8 {
				return message{}, fmt.Errorf("invalid tool call index")
			}
			for len(reply.ToolCalls) <= delta.Index {
				reply.ToolCalls = append(reply.ToolCalls, toolCall{})
			}
			call := &reply.ToolCalls[delta.Index]
			if delta.ID != "" {
				call.ID = delta.ID
			}
			if delta.Type != "" {
				call.Type = delta.Type
			}
			call.Function.Name += delta.Function.Name
			call.Function.Arguments += delta.Function.Arguments
		}
	}
	if err := stream.Err(); err != nil {
		return message{}, err
	}
	if finish != "stop" && finish != "tool_calls" {
		return message{}, fmt.Errorf("model did not finish the reply (%s)", finish)
	}
	if (finish == "tool_calls") != (len(reply.ToolCalls) > 0) {
		return message{}, fmt.Errorf("model returned an incomplete tool request")
	}
	for i := range reply.ToolCalls {
		call := &reply.ToolCalls[i]
		if call.ID == "" || call.Function.Name == "" {
			return message{}, fmt.Errorf("model returned an incomplete tool request")
		}
		if call.Type == "" {
			call.Type = "function"
		}
	}
	reply.Content = body.String()
	return reply, nil
}
