source "https://rubygems.org"

ruby file: ".ruby-version"

gem "rails", "~> 8.1.4", ">= 8.1.4.1"
gem "pg", "~> 1.1"
gem "puma", "8.1.2"
gem "jwt", "3.3.0"
gem "aws-sdk-sqs", "1.130.0"

# Transitive dependencies held to releases that are at least 14 days old.
gem "aws-sdk-core", "3.272.0", require: false
gem "aws-partitions", "1.1307.0", require: false
gem "aws-sigv4", "1.12.1", require: false
gem "aws-eventstream", "1.4.1", require: false
gem "jmespath", "1.6.2", require: false
gem "rexml", "3.4.4", require: false
gem "crass", "1.0.8", require: false
gem "json", "3.1.0", require: false
gem "rack", "3.2.8", require: false
gem "websocket-driver", "0.9.0", require: false
gem "websocket-extensions", "0.2.0", require: false

group :development, :test do
  gem "rspec-rails", "8.1.0"
  gem "rubocop-rails-omakase", require: false
  gem "rubocop", "1.92.3", require: false
  gem "rubocop-ast", "1.52.0", require: false
  gem "parser", "3.3.13.0", require: false
end
