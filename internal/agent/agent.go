package agent

import (
	"context"
	"fmt"
	"slices"
	"strings"
)

const (
	maxInputBytes = 12 << 10
	maxModelSteps = 8
)

func validatePrompt(prompt string) error {
	if strings.TrimSpace(prompt) == "" || len(prompt) > maxInputBytes {
		return fmt.Errorf("请发送一条不超过 12 KiB 的非空消息")
	}
	return nil
}

func research(ctx context.Context, workspace *Workspace, model *Model, brief string) (string, []string, error) {
	instructions, err := workspace.instructions()
	if err != nil {
		return "", nil, err
	}
	sources := []string{"AGENTS.md", "INDEX.md"}
	messages := []message{{Role: "system", Content: instructions}, {Role: "user", Content: brief}}
	for step := 0; step < maxModelSteps; step++ {
		reply, err := model.complete(ctx, messages, []tool{noteTool}, func(string) {})
		if err != nil {
			return "", sources, err
		}
		if len(reply.ToolCalls) == 0 {
			if strings.TrimSpace(reply.Content) == "" {
				return "", sources, fmt.Errorf("模型没有返回正文")
			}
			return reply.Content, sources, nil
		}
		if step+1 == maxModelSteps {
			break
		}
		messages = append(messages, reply)
		for _, call := range reply.ToolCalls {
			if err := ctx.Err(); err != nil {
				return "", sources, err
			}
			result := "Unknown tool."
			if call.Function.Name == noteTool.Function.Name && call.Type == "function" {
				var path string
				result, path, err = workspace.readNote(call.Function.Arguments)
				if err != nil {
					result = err.Error()
				} else if !slices.Contains(sources, path) {
					sources = append(sources, path)
				}
			}
			messages = append(messages, message{Role: "tool", ToolCallID: call.ID, Content: result})
		}
	}
	return "", sources, fmt.Errorf("这轮查阅次数已达上限，请把问题缩小一些")
}
