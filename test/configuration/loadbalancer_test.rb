require "test_helper"

class ConfigurationLoadbalancerTest < ActiveSupport::TestCase
  IAD_APPS = %w[ app-101.iad.example.com app-102.iad.example.com ]
  CHI_APPS = %w[ app-01.chi.example.com app-02.chi.example.com ]
  AMS_APPS = %w[ app-401.ams.example.com app-402.ams.example.com ]

  FIZZY_SCRIPT = {
    "lb-101.iad.example.com" => { targets: IAD_APPS, read_targets: [] },
    "lb-102.iad.example.com" => { targets: IAD_APPS, read_targets: [] },
    "lb-01.chi.example.com" => { targets: IAD_APPS, read_targets: CHI_APPS },
    "lb-02.chi.example.com" => { targets: IAD_APPS, read_targets: CHI_APPS },
    "lb-401.ams.example.com" => { targets: IAD_APPS, read_targets: AMS_APPS },
    "lb-402.ams.example.com" => { targets: IAD_APPS, read_targets: AMS_APPS }
  }

  setup do
    @config = Kamal::Configuration.create_from(config_file: Pathname.new("test/fixtures/deploy_like_fizzy.yml"), version: "1")
  end

  test "the load balancers get the same routing as Fizzy's script" do
    assert_equal FIZZY_SCRIPT.keys, @config.loadbalancer_hosts

    FIZZY_SCRIPT.each do |host, expected|
      options = deploy_options(host)

      assert_equal expected[:targets], options["target"], "targets on #{host}"
      assert_equal expected[:read_targets], options.fetch("read-target", []), "read targets on #{host}"
      assert_equal [ "app.fizzy.do" ], options["host"], "host on #{host}"
      assert options.key?("tls"), "TLS on #{host}"
      assert options.key?("force"), "force on #{host}"
      assert_equal [ "0s" ], options["writer-affinity-timeout"], "writer affinity on #{host}"
      assert_equal [ "/certificates" ], options["tls-acme-cache-path"], "ACME cache on #{host}"
    end
  end

  test "the app servers leave TLS and the certificates to the load balancers" do
    command = Kamal::Commands::App.new(@config, role: @config.role(:web), host: IAD_APPS.first).deploy(target: "fizzy-web-123")

    assert_no_match "--tls", command.join(" ")
    assert_match "--forward-headers", command.join(" ")
  end

  test "the jobs servers stay out of the load balancers" do
    FIZZY_SCRIPT.each_key do |host|
      refute_match "fizzy-jobs", deploy_options(host).values.flatten.join(" ")
    end
  end

  test "only the load balancers mount the certificates volume" do
    FIZZY_SCRIPT.each_key do |host|
      assert_match "load-balancer-certificates:/certificates", Kamal::Commands::Proxy.new(@config, host: host).run.join(" ")
    end

    (IAD_APPS + CHI_APPS + AMS_APPS).each do |host|
      assert_no_match "load-balancer-certificates", Kamal::Commands::Proxy.new(@config, host: host).run.join(" ")
    end
  end

  private
    def deploy_options(host)
      command = Kamal::Commands::App.new(@config, role: @config.role(:web), host: host).loadbalancer_deploy
      flags = command.map(&:to_s).select { |arg| arg.start_with?("--") }

      flags.each_with_object({}) do |flag, options|
        name, value = flag.delete_prefix("--").split("=", 2)
        options[name] = value&.delete('"')&.split(",")&.map { |entry| entry.delete_suffix(":80") }
      end
    end
end
