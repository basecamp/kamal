require_relative "cli_test_case"

class CliRegistryTest < CliTestCase
  test "setup" do
    run_command("setup").tap do |output|
      assert_match /docker login -u \[REDACTED\] --password-stdin < \S+ as .*@localhost/, output
      assert_match /docker login -u \[REDACTED\] --password-stdin < \S+ on 1.1.1.\d/, output
    end
  end

  test "setup skip local" do
    run_command("setup", "-L").tap do |output|
      assert_no_match /docker login -u \[REDACTED\] --password-stdin < \S+ as .*@localhost/, output
      assert_match /docker login -u \[REDACTED\] --password-stdin < \S+ on 1.1.1.\d/, output
    end
  end

  test "setup skip remote" do
    run_command("setup", "-R").tap do |output|
      assert_match /docker login -u \[REDACTED\] --password-stdin < \S+ as .*@localhost/, output
      assert_no_match /docker login -u \[REDACTED\] --password-stdin < \S+ on 1.1.1.\d/, output
    end
  end

  test "remove" do
    run_command("remove").tap do |output|
      assert_match /docker logout as .*@localhost/, output
      assert_match /docker logout on 1.1.1.\d/, output
    end
  end

  test "remove skip local" do
    run_command("remove", "-L").tap do |output|
      assert_no_match /docker logout as .*@localhost/, output
      assert_match /docker logout on 1.1.1.\d/, output
    end
  end

  test "remove skip remote" do
    run_command("remove", "-R").tap do |output|
      assert_match /docker logout as .*@localhost/, output
      assert_no_match /docker logout on 1.1.1.\d/, output
    end
  end

  test "setup with no docker" do
    stub_setup
    SSHKit::Backend::Abstract.any_instance.stubs(:execute)
      .with(:docker, "--version", "&&", :docker, :buildx, "version")
      .raises(SSHKit::Command::Failed.new("command not found"))

    assert_raises(Kamal::Cli::DependencyError) { run_command("setup") }
  end

  test "allow remote login with no docker" do
    stub_setup
    SSHKit::Backend::Abstract.any_instance.stubs(:execute)
      .with(:docker, "--version", "&&", :docker, :buildx, "version")
      .raises(SSHKit::Command::Failed.new("command not found"))

    SSHKit::Backend::Abstract.any_instance.stubs(:execute)
      .with { |*args| args[0..1] == [ :docker, :login ] }

    assert_nothing_raised { run_command("setup", "--skip-local") }
  end

  test "setup local registry" do
    run_command("setup", fixture: :with_local_registry).tap do |output|
      assert_match /docker start kamal-docker-registry || docker run --detach -p 127.0.0.1:5000:5000 --name kamal-docker-registry registry:2 as .*@localhost/, output
    end
  end

  test "remove local registry" do
    run_command("remove", fixture: :with_local_registry).tap do |output|
      assert_match /docker stop kamal-docker-registry && docker rm kamal-docker-registry as .*@localhost/, output
    end
  end

  test "login" do
    run_command("login").tap do |output|
      assert_match /docker login -u \[REDACTED\] --password-stdin < \S+ as .*@localhost/, output
      assert_match /docker login -u \[REDACTED\] --password-stdin < \S+ on 1.1.1.\d/, output
    end
  end

  test "login skip local" do
    run_command("login", "-L").tap do |output|
      assert_no_match /docker login -u \[REDACTED\] --password-stdin < \S+ as .*@localhost/, output
      assert_match /docker login -u \[REDACTED\] --password-stdin < \S+ on 1.1.1.\d/, output
    end
  end

  test "login skip remote" do
    run_command("login", "-R").tap do |output|
      assert_match /docker login -u \[REDACTED\] --password-stdin < \S+ as .*@localhost/, output
      assert_no_match /docker login -u \[REDACTED\] --password-stdin < \S+ on 1.1.1.\d/, output
    end
  end

  test "login sends the password through a private file" do
    SSHKit::Backend::Abstract.any_instance.stubs(:capture).with(:mktemp, "-d").returns("/tmp/tmp.kamal")
    SSHKit::Backend::Printer.any_instance.expects(:upload!)
      .with { |io, path, **options| io.string == "pw" && path == "/tmp/tmp.kamal/registry-password" && options == { mode: "0600" } }
      .at_least_once

    run_command("login", "-L").tap do |output|
      assert_match "docker login -u [REDACTED] --password-stdin < /tmp/tmp.kamal/registry-password on 1.1.1.1", output
      assert_match "rm -rf /tmp/tmp.kamal on 1.1.1.1", output
      assert_no_match "pw", output.gsub("[REDACTED]", "")
    end
  end

  test "login removes the password file when the login fails" do
    SSHKit::Backend::Abstract.any_instance.stubs(:capture).with(:mktemp, "-d").returns("/tmp/tmp.kamal")
    SSHKit::Backend::Abstract.any_instance.stubs(:execute)
    SSHKit::Backend::Abstract.any_instance.stubs(:execute)
      .with { |*args| args[0..1] == [ :docker, :login ] }
      .raises(SSHKit::Command::Failed.new("login failed"))
    SSHKit::Backend::Abstract.any_instance.expects(:execute).with(:rm, "-rf", "/tmp/tmp.kamal").at_least_once

    assert_raises(SSHKit::Runner::ExecuteError) { run_command("login", "-L") }
  end

  test "logout" do
    run_command("logout").tap do |output|
      assert_match /docker logout as .*@localhost/, output
      assert_match /docker logout on 1.1.1.\d/, output
    end
  end

  test "logout skip local" do
    run_command("logout", "-L").tap do |output|
      assert_no_match /docker logout as .*@localhost/, output
      assert_match /docker logout on 1.1.1.\d/, output
    end
  end

  test "logout skip remote" do
    run_command("logout", "-R").tap do |output|
      assert_match /docker logout as .*@localhost/, output
      assert_no_match /docker logout on 1.1.1.\d/, output
    end
  end

  test "login with local registry raises error" do
    error = assert_raises(RuntimeError) do
      run_command("login", fixture: :with_local_registry)
    end
    assert_match /Cannot use login command with a local registry. Use `kamal registry setup` instead./, error.message
  end

  test "logout with local registry raises error" do
    error = assert_raises(RuntimeError) do
      run_command("logout", fixture: :with_local_registry)
    end
    assert_match /Cannot use logout command with a local registry. Use `kamal registry remove` instead./, error.message
  end

  private
    def run_command(*command, fixture: :with_accessories)
      stdouted { Kamal::Cli::Registry.start([ *command, "-c", "test/fixtures/deploy_#{fixture}.yml" ]) }
    end
end
