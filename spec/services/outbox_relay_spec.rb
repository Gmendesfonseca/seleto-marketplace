require "rails_helper"

RSpec.describe OutboxRelay do
  include ActiveSupport::Testing::TimeHelpers

  # Stands in for SqsPublisher; the block decides whether and how a send fails.
  class FakePublisher
    attr_reader :bodies

    def initialize(&on_publish)
      @bodies = []
      @on_publish = on_publish
    end

    def publish(body)
      @on_publish&.call(body)
      @bodies << body
    end
  end

  def create_event(id: SecureRandom.uuid, occurred_at: Time.current, **attrs)
    OutboxEvent.create!({ id: id, event_type: "escrow.funded", occurred_at: occurred_at,
                          payload: { eventId: id, type: "escrow.funded" } }.merge(attrs))
  end

  def relay(publisher, **options)
    described_class.new(publisher: publisher, logger: Logger.new(nil), **options)
  end

  describe "#run_once" do
    it "publishes the payload as JSON and marks the row published" do
      event = create_event
      publisher = FakePublisher.new

      expect(relay(publisher).run_once).to eq(1)

      expect(JSON.parse(publisher.bodies.sole)).to eq("eventId" => event.id, "type" => "escrow.funded")
      expect(event.reload.published_at).to be_within(5.seconds).of(Time.current)
      expect(event.attempts).to eq(0)
    end

    it "does not send a published row again" do
      create_event(published_at: Time.current)
      publisher = FakePublisher.new

      expect(relay(publisher).run_once).to eq(0)
      expect(publisher.bodies).to be_empty
    end

    it "keeps the row unpublished on a failure, counts the attempt and records the error" do
      event = create_event
      publisher = FakePublisher.new { raise Aws::SQS::Errors::ServiceError.new(nil, "queue unreachable") }

      expect(relay(publisher).run_once).to eq(1)

      expect(event.reload).to have_attributes(published_at: nil, attempts: 1)
      expect(event.last_error).to include("queue unreachable")
      expect(event.next_attempt_at).to be > Time.current
    end

    it "does not retry before the backoff elapses, then publishes and keeps the attempt count" do
      event = create_event
      failing = FakePublisher.new { raise "down" }
      relay(failing).run_once

      expect(relay(FakePublisher.new).run_once).to eq(0)

      recovered = FakePublisher.new
      travel_to(1.hour.from_now) { relay(recovered).run_once }

      expect(recovered.bodies.size).to eq(1)
      expect(event.reload.published_at).to be_present
      expect(event.attempts).to eq(1)
    end

    it "backs off longer after each failed attempt, up to a cap" do
      event = create_event
      failing = FakePublisher.new { raise "down" }
      delays = []

      4.times do
        travel_to(event.reload.next_attempt_at + 1.second) do
          relay(failing).run_once
          delays << (event.reload.next_attempt_at - Time.current)
        end
      end

      expect(delays).to eq(delays.sort)
      expect(delays.uniq.size).to eq(delays.size)
      expect(delays.last).to be <= described_class::MAX_BACKOFF + 1
    end

    it "sends one failing row's neighbours anyway and respects the batch size" do
      first = create_event(occurred_at: 3.minutes.ago)
      second = create_event(occurred_at: 2.minutes.ago)
      third = create_event(occurred_at: 1.minute.ago)
      publisher = FakePublisher.new { |body| raise "boom" if body.include?(first.id) }

      expect(relay(publisher, batch_size: 2).run_once).to eq(2)

      expect([ first, second, third ].map { |e| e.reload.published_at.present? }).to eq([ false, true, false ])
    end
  end

  describe "with two relays" do
    self.use_transactional_tests = false

    before { OutboxEvent.delete_all }
    after { OutboxEvent.delete_all }

    it "never sends a row the other relay is holding (SKIP LOCKED)" do
      4.times { |i| create_event(occurred_at: (4 - i).minutes.ago) }
      second_sent = FakePublisher.new
      second_finished = nil

      first = FakePublisher.new do
        next if second_finished

        second = Thread.new do
          ActiveRecord::Base.connection_pool.with_connection { relay(second_sent, batch_size: 2).run_once }
        end
        second_finished = second.join(3)
        second.kill unless second_finished
      end
      relay(first, batch_size: 2).run_once

      expect(second_finished).not_to be_nil
      all = first.bodies + second_sent.bodies
      expect(all.size).to eq(4)
      expect(all.uniq.size).to eq(4)
      expect(OutboxEvent.unpublished.count).to eq(0)
    end
  end
end
