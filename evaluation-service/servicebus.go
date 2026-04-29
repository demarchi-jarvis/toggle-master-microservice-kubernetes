package main

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"time"

	"github.com/Azure/azure-sdk-for-go/sdk/messaging/azservicebus"
)

// [Fix D] sender é criado uma única vez e reutilizado — elimina overhead de handshake AMQP por evento
type ServiceBusSender struct {
	sender *azservicebus.Sender
}

func NewServiceBusSender(connectionString, queueName string) (*ServiceBusSender, error) {
	client, err := azservicebus.NewClientFromConnectionString(connectionString, nil)
	if err != nil {
		return nil, fmt.Errorf("erro ao criar cliente Service Bus: %w", err)
	}

	// [Fix D] sender criado aqui, reutilizado em todos os SendEvent()
	sender, err := client.NewSender(queueName, nil)
	if err != nil {
		return nil, fmt.Errorf("erro ao criar sender Service Bus: %w", err)
	}

	return &ServiceBusSender{sender: sender}, nil
}

func (s *ServiceBusSender) SendEvent(userID, flagName string, result bool) error {
	event := EvaluationEvent{
		UserID:    userID,
		FlagName:  flagName,
		Result:    result,
		Timestamp: time.Now().UTC(),
	}

	body, err := json.Marshal(event)
	if err != nil {
		return fmt.Errorf("erro ao serializar evento: %w", err)
	}

	// [Fix D] reutiliza s.sender — sem criação de nova conexão por evento
	err = s.sender.SendMessage(context.Background(), &azservicebus.Message{
		Body: body,
	}, nil)
	if err != nil {
		return fmt.Errorf("erro ao enviar mensagem para Service Bus: %w", err)
	}

	log.Printf("Evento de avaliação enviado para Service Bus (Flag: %s)", flagName)
	return nil
}
