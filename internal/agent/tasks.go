package agent

import (
	"context"
	"fmt"
	"slices"
	"strings"
	"sync"
	"time"
)

const (
	taskRunning   = "查阅中"
	taskDone      = "已完成"
	taskStopped   = "已停止"
	taskFailed    = "未完成"
	maxActive     = 2
	maxRecent     = 20
	taskTimeLimit = 3 * time.Minute
)

type Task struct {
	ID      int
	Brief   string
	Status  string
	Answer  string
	Sources []string
}

type Tasks struct {
	ctx       context.Context
	workspace *Workspace
	model     *Model
	mu        sync.Mutex
	workers   sync.WaitGroup
	active    map[int]context.CancelFunc
	recent    []Task
	ready     []Task
	notice    chan struct{}
	nextID    int
}

func NewTasks(ctx context.Context, workspace *Workspace, model *Model) *Tasks {
	return &Tasks{ctx: ctx, workspace: workspace, model: model, active: make(map[int]context.CancelFunc), notice: make(chan struct{}, 1)}
}

func (t *Tasks) Start(brief string) (Task, error) {
	brief = strings.TrimSpace(brief)
	if err := validatePrompt(brief); err != nil {
		return Task{}, err
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	if err := t.ctx.Err(); err != nil {
		return Task{}, err
	}
	if len(t.active) >= maxActive {
		return Task{}, fmt.Errorf("已有 %d 项查阅在进行，可用 /tasks 查看或 /stop 停止一项", maxActive)
	}
	if len(t.recent) >= maxRecent {
		for index, task := range t.recent {
			if task.Status != taskRunning {
				t.recent = slices.Delete(t.recent, index, index+1)
				break
			}
		}
	}
	t.nextID++
	task := Task{ID: t.nextID, Brief: brief, Status: taskRunning}
	ctx, cancel := context.WithTimeout(t.ctx, taskTimeLimit)
	t.active[task.ID] = cancel
	t.recent = append(t.recent, task)
	t.workers.Go(func() {
		defer cancel()
		answer, sources, err := research(ctx, t.workspace, t.model, task.Brief)
		t.finish(task, answer, sources, err)
	})
	return task, nil
}

func (t *Tasks) finish(task Task, answer string, sources []string, err error) {
	t.mu.Lock()
	defer t.mu.Unlock()
	delete(t.active, task.ID)
	for index := range t.recent {
		current := &t.recent[index]
		if current.ID != task.ID || current.Status == taskStopped {
			continue
		}
		task.Status, task.Answer, task.Sources = taskDone, answer, sources
		if err != nil {
			task.Status, task.Answer = taskFailed, err.Error()
		}
		*current = task
		t.ready = append(t.ready, task)
		select {
		case t.notice <- struct{}{}:
		default:
		}
		return
	}
}

func (t *Tasks) Stop(id int) bool {
	t.mu.Lock()
	defer t.mu.Unlock()
	for index := range t.recent {
		task := &t.recent[index]
		if task.ID == id && task.Status == taskRunning {
			task.Status = taskStopped
			t.active[id]()
			return true
		}
	}
	return false
}

func (t *Tasks) List() []Task {
	t.mu.Lock()
	defer t.mu.Unlock()
	return slices.Clone(t.recent)
}

func (t *Tasks) Notify() <-chan struct{} { return t.notice }

func (t *Tasks) Results() []Task {
	t.mu.Lock()
	defer t.mu.Unlock()
	results := t.ready
	t.ready = nil
	return results
}

func (t *Tasks) Wait() { t.workers.Wait() }
