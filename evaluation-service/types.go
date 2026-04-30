package main

import "fmt"

// --- Estruturas de Dados ---

// Flag espelha a resposta do flag-service
type Flag struct {
	ID          int    `json:"id"`
	Name        string `json:"name"`
	Description string `json:"description"`
	IsEnabled   bool   `json:"is_enabled"`
}

// TargetingRule espelha a resposta do targeting-service
type TargetingRule struct {
	ID         int    `json:"id"`
	FlagName   string `json:"flag_name"`
	IsEnabled  bool   `json:"is_enabled"`
	Rules      Rule   `json:"rules"` // O objeto JSONB
}

// Rule é o objeto JSONB aninhado.
// PERCENTAGE usa "value": 50; USER_LIST usa "values": ["a","b"] (plural, legado).
// O evaluator lê Values primeiro, recai em Value para compatibilidade.
type Rule struct {
	Type   string      `json:"type"`             // "PERCENTAGE" | "USER_LIST"
	Value  interface{} `json:"value,omitempty"`  // PERCENTAGE: número; USER_LIST: lista (alternativo)
	Values interface{} `json:"values,omitempty"` // USER_LIST: lista (canônico)
}

// CombinedFlagInfo é a estrutura que salvamos no cache
type CombinedFlagInfo struct {
	Flag *Flag
	Rule *TargetingRule
}

// NotFoundError é um erro customizado
type NotFoundError struct {
	FlagName string
}
func (e *NotFoundError) Error() string {
	return fmt.Sprintf("flag ou regra '%s' não encontrada", e.FlagName)
}