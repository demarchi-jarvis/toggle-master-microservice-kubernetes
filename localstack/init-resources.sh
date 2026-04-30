#!/bin/bash
echo "Initializing LocalStack resources..."

# Create SQS queue
awslocal sqs create-queue --queue-name evaluation-events

# Create DynamoDB table
awslocal dynamodb create-table \
  --table-name ToggleMasterAnalytics \
  --attribute-definitions AttributeName=event_id,AttributeType=S \
  --key-schema AttributeName=event_id,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST

echo "LocalStack resources initialized successfully!"
