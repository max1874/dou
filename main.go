package main

import (
	"bufio"
	"context"
	"errors"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"strings"
	"unicode"

	"github.com/max1874/personal-agent/internal/agent"
)

func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, "personal-agent:", err)
		os.Exit(1)
	}
}

func run() error {
	dir := flag.String("workspace", ".", "directory containing AGENTS.md and INDEX.md")
	flag.Parse()
	if flag.NArg() != 0 {
		return errors.New("start an interactive chat without positional arguments")
	}

	workspace, err := agent.OpenWorkspace(*dir)
	if err != nil {
		return err
	}
	defer workspace.Close()
	model, err := agent.NewModel(os.Getenv("PERSONAL_AGENT_BASE_URL"), os.Getenv("PERSONAL_AGENT_MODEL"), os.Getenv("PERSONAL_AGENT_API_KEY"))
	if err != nil {
		return err
	}
	chat := agent.NewChat(workspace, model)

	fmt.Println("Personal Agent  ·  /new 新对话  ·  /quit 退出")
	input := bufio.NewScanner(os.Stdin)
	input.Buffer(make([]byte, 4096), 1<<20)
	for {
		fmt.Print("\n你 › ")
		if !input.Scan() {
			fmt.Println()
			return input.Err()
		}
		switch prompt := strings.TrimSpace(input.Text()); prompt {
		case "":
		case "/new":
			chat.Reset()
			fmt.Println("已开始新对话。")
		case "/quit":
			return nil
		default:
			ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
			started := false
			err := chat.Reply(ctx, prompt, func(text string) {
				text = strings.Map(func(r rune) rune {
					if unicode.IsControl(r) && r != '\n' && r != '\t' {
						return -1
					}
					return r
				}, text)
				if !started {
					fmt.Print("助手 › ")
					started = true
				}
				fmt.Print(text)
			})
			stop()
			if started {
				fmt.Println()
			}
			if errors.Is(err, context.Canceled) {
				fmt.Fprintln(os.Stderr, "已中断。")
			} else if err != nil {
				fmt.Fprintln(os.Stderr, "这轮没有完成：", err)
			}
		}
	}
}
