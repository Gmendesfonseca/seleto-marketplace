require "aws-sdk-sqs"

# Sends one message body to a standard SQS queue. The endpoint comes from AWS_ENDPOINT_URL so a local
# emulator can stand in for AWS; credentials and region come from the usual AWS_* variables.
class SqsPublisher
  DEFAULT_QUEUE_NAME = "seleto-ledger-events".freeze

  def initialize(client: nil, queue_name: ENV.fetch("SQS_QUEUE_NAME", DEFAULT_QUEUE_NAME))
    @client = client || Aws::SQS::Client.new(
      { region: ENV.fetch("AWS_REGION", "us-east-1"), endpoint: ENV["AWS_ENDPOINT_URL"].presence }.compact
    )
    @queue_name = queue_name
  end

  def publish(body)
    @client.send_message(queue_url: queue_url, message_body: body)
  end

  private

  def queue_url
    @queue_url ||= @client.get_queue_url(queue_name: @queue_name).queue_url
  end
end
