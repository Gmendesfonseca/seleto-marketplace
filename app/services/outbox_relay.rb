# Moves unpublished outbox rows to the queue. Delivery is at-least-once: a crash after a send but
# before the row is marked sends it again on the next poll, which consumers absorb by eventId.
# Several relays can run at once: each batch is claimed with FOR UPDATE SKIP LOCKED, so a row held by
# one relay is skipped by the others.
class OutboxRelay
  BATCH_SIZE = 10
  POLL_INTERVAL = 1
  MAX_BACKOFF = 300

  def initialize(publisher: SqsPublisher.new, batch_size: BATCH_SIZE, logger: Rails.logger)
    @publisher = publisher
    @batch_size = batch_size
    @logger = logger
    @running = true
  end

  # Handles one batch and returns how many rows it claimed.
  def run_once
    OutboxEvent.transaction do
      batch = OutboxEvent.unpublished
                         .where(next_attempt_at: ..Time.current)
                         .order(:occurred_at)
                         .limit(@batch_size)
                         .lock("FOR UPDATE SKIP LOCKED")
                         .to_a
      batch.each { |event| deliver(event) }
      batch.size
    end
  end

  def run
    trap_signals
    while @running
      claimed = poll
      sleep(POLL_INTERVAL) if claimed.zero? && @running
    end
  end

  def stop
    @running = false
  end

  private

  def poll
    run_once
  rescue ActiveRecord::ActiveRecordError => e
    @logger.error("outbox relay could not poll: #{e.class}: #{e.message}")
    0
  end

  def deliver(event)
    @publisher.publish(event.payload.to_json)
    event.update!(published_at: Time.current)
  rescue StandardError => e
    attempts = event.attempts + 1
    @logger.warn("outbox event #{event.id} not published (attempt #{attempts}): #{e.class}")
    event.update!(attempts: attempts, last_error: "#{e.class}: #{e.message}".truncate(500),
                  next_attempt_at: Time.current + backoff(attempts))
  end

  def backoff(attempts)
    [ 2**attempts, MAX_BACKOFF ].min.seconds
  end

  def trap_signals
    %w[TERM INT].each { |signal| trap(signal) { @running = false } }
  end
end
