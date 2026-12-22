require_relative "../cli_test_case"

class CliHealthcheckPollerTest < CliTestCase
  setup do
    KAMAL.configure config_file: Pathname.new("test/fixtures/deploy_simple.yml")
    freeze_time
    @started_at = Time.now
    Kamal::Cli::Healthcheck::Poller.stubs(:sleep).with { |seconds| travel(seconds) || true }
  end

  test "notices a slow container shortly after it is healthy" do
    wait_for_container healthy_after: 22

    assert_in_delta 22, elapsed, 3
  end

  test "gives up after the deploy timeout" do
    assert_raises(Kamal::Cli::Healthcheck::Error) { wait_for_container healthy_after: 60 }

    assert_equal 30, elapsed
  end

  private
    def wait_for_container(healthy_after:)
      stdouted do
        Kamal::Cli::Healthcheck::Poller.wait_for_healthy { elapsed >= healthy_after ? "healthy" : "starting" }
      end
    end

    def elapsed
      Time.now - @started_at
    end
end
