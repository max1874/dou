package agent

import (
	"context"
	"fmt"
	"strings"
)

const (
	maxHistoryBytes = 24 << 10
	maxInputBytes   = 12 << 10
	maxModelSteps   = 8
)

type Chat struct {
	workspace *Workspace
	model     *Model
	history   []message
}

func NewChat(workspace *Workspace, model *Model) *Chat {
	return &Chat{workspace: workspace, model: model}
}

func (c *Chat) Reset() { c.history = nil }

func (c *Chat) Reply(ctx context.Context, prompt string, emit func(string)) error {
	if strings.TrimSpace(prompt) == "" || len(prompt) > maxInputBytes {
		return fmt.Errorf("请发送一条不超过 12 KiB 的非空消息")
	}
	instructions, err := c.workspace.instructions()
	if err != nil {
		return err
	}
	user := message{Role: "user", Content: prompt}
	messages := append([]message{{Role: "system", Content: instructions}}, c.history...)
	messages = append(messages, user)

	for step := 0; step < maxModelSteps; step++ {
		reply, err := c.model.complete(ctx, messages, emit)
		if err != nil {
			return err
		}
		if len(reply.ToolCalls) == 0 {
			if strings.TrimSpace(reply.Content) == "" {
				return fmt.Errorf("模型没有返回正文")
			}
			c.history = append(c.history, user, reply)
			keep := len(c.history)
			bytes := 0
			for keep >= 2 && len(c.history)-keep < 12 {
				bytes += len(c.history[keep-2].Content) + len(c.history[keep-1].Content)
				if bytes > maxHistoryBytes {
					break
				}
				keep -= 2
			}
			c.history = append([]message(nil), c.history[keep:]...)
			return nil
		}
		if step+1 == maxModelSteps {
			break
		}
		if reply.Content != "" {
			emit("\n")
		}
		messages = append(messages, reply)
		for _, call := range reply.ToolCalls {
			if err := ctx.Err(); err != nil {
				return err
			}
			result := "Unknown tool."
			if call.Function.Name == noteTool.Function.Name && call.Type == "function" {
				result, err = c.workspace.readNote(call.Function.Arguments)
				if err != nil {
					result = err.Error()
				}
			}
			messages = append(messages, message{Role: "tool", ToolCallID: call.ID, Content: result})
		}
	}
	return fmt.Errorf("这轮查阅次数已达上限，请把问题缩小一些")
}
