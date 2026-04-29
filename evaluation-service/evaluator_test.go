package main

import (
	"testing"
)

func TestGetDeterministicBucket_Determinism(t *testing.T) {
	input := "user-123|my-flag"
	first := getDeterministicBucket(input)
	for i := 0; i < 100; i++ {
		if got := getDeterministicBucket(input); got != first {
			t.Fatalf("getDeterministicBucket não é determinístico: got %d, want %d", got, first)
		}
	}
}

func TestGetDeterministicBucket_Range(t *testing.T) {
	inputs := []string{"user-1|flag-a", "user-2|flag-b", "abc|xyz", "x|y"}
	for _, input := range inputs {
		bucket := getDeterministicBucket(input)
		if bucket < 0 || bucket >= 100 {
			t.Errorf("bucket fora do range [0,100): input=%q bucket=%d", input, bucket)
		}
	}
}

func TestGetDeterministicBucket_NoCollision(t *testing.T) {
	// userID="ab" flagName="c"  vs  userID="a" flagName="bc" — sem separador colidiriam
	b1 := getDeterministicBucket("ab|c")
	b2 := getDeterministicBucket("a|bc")
	// Não é garantido que sejam diferentes, mas o separador reduz colisões.
	// Aqui verificamos apenas que a função aceita os dois inputs sem pânico.
	_ = b1
	_ = b2
}

func TestRunEvaluationLogic_FlagDisabled(t *testing.T) {
	a := &App{}
	info := &CombinedFlagInfo{
		Flag: &Flag{Name: "test-flag", IsEnabled: false},
		Rule: nil,
	}
	if got := a.runEvaluationLogic(info, "user-1"); got != false {
		t.Errorf("flag desabilitada deve retornar false, got %v", got)
	}
}

func TestRunEvaluationLogic_NoRule(t *testing.T) {
	a := &App{}
	info := &CombinedFlagInfo{
		Flag: &Flag{Name: "test-flag", IsEnabled: true},
		Rule: nil,
	}
	if got := a.runEvaluationLogic(info, "user-1"); got != true {
		t.Errorf("flag habilitada sem regra deve retornar true, got %v", got)
	}
}

func TestRunEvaluationLogic_RuleDisabled(t *testing.T) {
	a := &App{}
	info := &CombinedFlagInfo{
		Flag: &Flag{Name: "test-flag", IsEnabled: true},
		Rule: &TargetingRule{IsEnabled: false, Rules: Rule{Type: "PERCENTAGE", Value: float64(100)}},
	}
	if got := a.runEvaluationLogic(info, "user-1"); got != true {
		t.Errorf("regra desabilitada deve retornar true (sem restrição), got %v", got)
	}
}

func TestRunEvaluationLogic_Percentage100(t *testing.T) {
	a := &App{}
	info := &CombinedFlagInfo{
		Flag: &Flag{Name: "test-flag", IsEnabled: true},
		Rule: &TargetingRule{
			IsEnabled: true,
			Rules:     Rule{Type: "PERCENTAGE", Value: float64(100)},
		},
	}
	users := []string{"user-1", "user-2", "user-abc", "admin"}
	for _, u := range users {
		if got := a.runEvaluationLogic(info, u); got != true {
			t.Errorf("PERCENTAGE=100 deve retornar true para qualquer user, got false para %q", u)
		}
	}
}

func TestRunEvaluationLogic_Percentage0(t *testing.T) {
	a := &App{}
	info := &CombinedFlagInfo{
		Flag: &Flag{Name: "test-flag", IsEnabled: true},
		Rule: &TargetingRule{
			IsEnabled: true,
			Rules:     Rule{Type: "PERCENTAGE", Value: float64(0)},
		},
	}
	users := []string{"user-1", "user-2", "user-abc", "admin"}
	for _, u := range users {
		if got := a.runEvaluationLogic(info, u); got != false {
			t.Errorf("PERCENTAGE=0 deve retornar false para qualquer user, got true para %q", u)
		}
	}
}

func TestRunEvaluationLogic_UserList_Match(t *testing.T) {
	a := &App{}
	info := &CombinedFlagInfo{
		Flag: &Flag{Name: "test-flag", IsEnabled: true},
		Rule: &TargetingRule{
			IsEnabled: true,
			Rules:     Rule{Type: "USER_LIST", Value: []interface{}{"user-beta", "user-vip"}},
		},
	}
	if got := a.runEvaluationLogic(info, "user-beta"); got != true {
		t.Errorf("USER_LIST deve retornar true para user na lista")
	}
	if got := a.runEvaluationLogic(info, "user-comum"); got != false {
		t.Errorf("USER_LIST deve retornar false para user fora da lista")
	}
}

func TestRunEvaluationLogic_NilFlag(t *testing.T) {
	a := &App{}
	info := &CombinedFlagInfo{Flag: nil, Rule: nil}
	if got := a.runEvaluationLogic(info, "user-1"); got != false {
		t.Errorf("flag nil deve retornar false, got %v", got)
	}
}
