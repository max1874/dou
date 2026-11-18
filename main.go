package main

import (
	"bufio"
	"context"
	"errors"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"unicode"

	"github.com/max1874/dou-agent/internal/agent"
)

func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, "dou:", err)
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
	model, err := agent.NewModel(os.Getenv("DOU_BASE_URL"), os.Getenv("DOU_MODEL"), os.Getenv("DOU_API_KEY"))
	if err != nil {
		return err
	}
	ctx, cancel := context.WithCancel(context.Background())
	tasks := agent.NewTasks(ctx, workspace, model)
	defer func() { cancel(); tasks.Wait() }()
	router := agent.NewRouter(model, tasks)
	terminal(ctx, router, tasks)
	return nil
}

func terminal(ctx context.Context, router *agent.Router, tasks *agent.Tasks) {
	fmt.Println("Dou  ·  /tasks 查阅进度  ·  /stop 编号  ·  /new 新对话  ·  /quit 退出")
	input := scanInput(ctx)
	fmt.Print("\n你 › ")
	for {
		select {
		case <-tasks.Notify():
			if showResults(tasks) {
				fmt.Print("\n你 › ")
			}
		case line, open := <-input:
			if !open || !handleInput(ctx, router, tasks, line) {
				fmt.Println()
				return
			}
			showResults(tasks)
			fmt.Print("\n你 › ")
		}
	}
}

func scanInput(ctx context.Context) <-chan string {
	lines := make(chan string)
	go func() {
		defer close(lines)
		input := bufio.NewScanner(os.Stdin)
		input.Buffer(make([]byte, 4096), 1<<20)
		for input.Scan() {
			select {
			case lines <- strings.TrimSpace(input.Text()):
			case <-ctx.Done():
				return
			}
		}
		if err := input.Err(); err != nil {
			fmt.Fprintln(os.Stderr, "无法读取输入：", err)
		}
	}()
	return lines
}

func handleInput(ctx context.Context, router *agent.Router, tasks *agent.Tasks, line string) bool {
	command, argument, _ := strings.Cut(line, " ")
	switch command {
	case "":
	case "/new":
		router.Reset()
		fmt.Println("已开始新对话。")
	case "/quit":
		return false
	case "/tasks":
		list := tasks.List()
		if len(list) == 0 {
			fmt.Println("还没有后台查阅。")
		}
		for _, task := range list {
			fmt.Printf("Dou #%d · %s · %s\n", task.ID, task.Status, clean(task.Brief))
		}
	case "/stop":
		id, err := strconv.Atoi(strings.TrimSpace(argument))
		if err != nil || id <= 0 {
			fmt.Println("用法：/stop 编号")
		} else if tasks.Stop(id) {
			fmt.Printf("Dou #%d · 已停止\n", id)
		} else {
			fmt.Printf("没有正在查阅的任务 #%d。\n", id)
		}
	default:
		turn, stop := signal.NotifyContext(ctx, os.Interrupt)
		started := false
		task, err := router.Reply(turn, line, func(text string) {
			if !started {
				fmt.Print("Dou › ")
				started = true
			}
			fmt.Print(clean(text))
		})
		stop()
		if started {
			fmt.Println()
		}
		if errors.Is(err, context.Canceled) {
			fmt.Fprintln(os.Stderr, "已中断。")
		} else if err != nil {
			fmt.Fprintln(os.Stderr, "这轮没有完成：", clean(err.Error()))
		} else if task != nil {
			fmt.Printf("Dou #%d · 正在后台查阅，可以继续聊。\n", task.ID)
		}
	}
	return true
}

func showResults(tasks *agent.Tasks) bool {
	results := tasks.Results()
	for _, task := range results {
		fmt.Printf("\nDou #%d · %s\n%s\n", task.ID, task.Status, clean(task.Answer))
		if len(task.Sources) != 0 {
			fmt.Println("实际读取：" + clean(strings.Join(task.Sources, " → ")))
		}
	}
	return len(results) != 0
}

func clean(text string) string {
	return strings.Map(func(r rune) rune {
		if unicode.IsControl(r) && r != '\n' && r != '\t' {
			return -1
		}
		return r
	}, text)
}
