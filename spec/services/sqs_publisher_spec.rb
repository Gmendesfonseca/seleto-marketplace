require "rails_helper"

RSpec.describe SqsPublisher do
  let(:client) { Aws::SQS::Client.new(stub_responses: true, region: "us-east-1") }
  let(:publisher) { described_class.new(client: client, queue_name: "seleto-ledger-events") }

  before { client.stub_responses(:get_queue_url, queue_url: "http://queue.test/000000000000/seleto-ledger-events") }

  def requests(operation)
    client.api_requests.select { |request| request[:operation_name] == operation }.map { |request| request[:params] }
  end

  it "sends the body to the queue resolved by name" do
    publisher.publish('{"eventId":"e1"}')

    expect(requests(:get_queue_url)).to eq([ { queue_name: "seleto-ledger-events" } ])
    expect(requests(:send_message)).to eq([
      { queue_url: "http://queue.test/000000000000/seleto-ledger-events", message_body: '{"eventId":"e1"}' }
    ])
  end

  it "resolves the queue url once" do
    2.times { publisher.publish("{}") }

    expect(requests(:get_queue_url).size).to eq(1)
    expect(requests(:send_message).size).to eq(2)
  end
end
