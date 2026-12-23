require "test_helper"

class ConfigurationTest < ActiveSupport::TestCase
  setup do
    ENV["RAILS_MASTER_KEY"] = "456"
    ENV["VERSION"] = "missing"

    @deploy = {
      service: "app", image: "dhh/app",
      registry: { "username" => "dhh", "password" => "secret" },
      builder: { "arch" => "amd64" },
      env: { "REDIS_URL" => "redis://x/y" },
      servers: [ "1.1.1.1", "1.1.1.2" ],
      volumes: [ "/local/path:/container/path" ]
    }

    @config = Kamal::Configuration.new(@deploy)

    @deploy_with_roles = @deploy.dup.merge({
      servers: { "web" => [ "1.1.1.1", "1.1.1.2" ], "workers" => { "hosts" => [ "1.1.1.1", "1.1.1.3" ] } } })

    @config_with_roles = Kamal::Configuration.new(@deploy_with_roles)
  end

  teardown do
    ENV.delete("RAILS_MASTER_KEY")
    ENV.delete("VERSION")
  end

  %i[ service image registry ].each do |key|
    test "#{key} config required" do
      assert_raise(Kamal::ConfigurationError) do
        Kamal::Configuration.new @deploy.tap { |config| config.delete key }
      end
    end
  end

  %w[ username password ].each do |key|
    test "registry #{key} required" do
      assert_raise(Kamal::ConfigurationError) do
        Kamal::Configuration.new @deploy.tap { |config| config[:registry].delete key }
      end
    end
  end

  test "image uses service name if registry is local" do
    assert_equal "app", Kamal::Configuration.new(@deploy.tap {
      _1[:registry] = { "server" => "localhost:5000" }
      _1.delete(:image)
    }).image
  end

  test "image uses image if registry is local" do
    assert_equal "dhh/app", Kamal::Configuration.new(@deploy.tap {
      _1[:registry] = { "server" => "localhost:5000" }
    }).image
  end

  test "service name valid" do
    assert_nothing_raised do
      Kamal::Configuration.new(@deploy.tap { |config| config[:service] = "hey-app1_primary" })
      Kamal::Configuration.new(@deploy.tap { |config| config[:service] = "MyApp" })
    end
  end

  test "service name invalid" do
    assert_raise(Kamal::ConfigurationError) do
      Kamal::Configuration.new @deploy.tap { |config| config[:service] = "app.com" }
    end
  end

  test "servers required" do
    assert_raise(Kamal::ConfigurationError) do
      Kamal::Configuration.new @deploy.tap { |config| config.delete(:servers) }
    end
  end

  test "servers not required with accessories" do
    assert_nothing_raised do
      @deploy.delete(:servers)
      @deploy[:accessories] = { "foo" => { "image" => "foo/bar", "host" => "1.1.1.1" } }

      Kamal::Configuration.new(@deploy)
    end
  end

  test "roles" do
    assert_equal %w[ web ], @config.roles.collect(&:name)
    assert_equal %w[ web workers ], @config_with_roles.roles.collect(&:name)
  end

  test "role" do
    assert @config.role(:web).name.web?
    assert_equal "workers", @config_with_roles.role(:workers).name
    assert_nil @config.role(:missing)
  end

  test "all hosts" do
    assert_equal [ "1.1.1.1", "1.1.1.2" ], @config.all_hosts
    assert_equal [ "1.1.1.1", "1.1.1.2", "1.1.1.3" ], @config_with_roles.all_hosts
  end

  test "primary host" do
    assert_equal "1.1.1.1", @config.primary_host
    assert_equal "1.1.1.1", @config_with_roles.primary_host
  end

  test "proxy hosts" do
    assert_equal [ "1.1.1.1", "1.1.1.2" ], @config_with_roles.proxy_hosts

    @deploy_with_roles[:servers]["workers"]["proxy"] = true
    config = Kamal::Configuration.new(@deploy_with_roles)

    assert_equal [ "1.1.1.1", "1.1.1.2", "1.1.1.3" ], config.proxy_hosts
  end

  test "filtered proxy hosts" do
    assert_equal [ "1.1.1.1", "1.1.1.2" ], @config_with_roles.proxy_hosts

    @deploy_with_roles[:servers]["workers"]["proxy"] = true
    config = Kamal::Configuration.new(@deploy_with_roles)

    assert_equal [ "1.1.1.1", "1.1.1.2", "1.1.1.3" ], config.proxy_hosts
  end

  test "version no git repo" do
    ENV.delete("VERSION")

    Kamal::Git.expects(:used?).returns(nil)
    error = assert_raises(RuntimeError) { @config.version }
    assert_match /no git repository found/, error.message
  end

  test "version from git committed" do
    ENV.delete("VERSION")

    Kamal::Git.expects(:revision).returns("git-version")
    Kamal::Git.expects(:uncommitted_changes).returns("")
    assert_equal "git-version", @config.version
  end

  test "version from git uncommitted" do
    ENV.delete("VERSION")

    Kamal::Git.expects(:revision).returns("git-version")
    Kamal::Git.expects(:uncommitted_changes).returns("M   file\n")
    assert_equal "git-version", @config.version
  end

  test "version from uncommitted context" do
    ENV.delete("VERSION")

    config = Kamal::Configuration.new(@deploy.tap { |c| c[:builder]["context"] = "." })

    Kamal::Git.expects(:revision).returns("git-version")
    Kamal::Git.expects(:uncommitted_changes).returns("M   file\n")
    assert_match /^git-version_uncommitted_[0-9a-f]{16}$/, config.version
  end

  test "version from env" do
    ENV["VERSION"] = "env-version"
    assert_equal "env-version", @config.version
  end

  test "version from arg" do
    @config.version = "arg-version"
    assert_equal "arg-version", @config.version
  end

  test "repository" do
    assert_equal "dhh/app", @config.repository

    config = Kamal::Configuration.new(@deploy.tap { |c| c[:registry].merge!({ "server" => "ghcr.io" }) })
    assert_equal "ghcr.io/dhh/app", config.repository
  end

  test "absolute image" do
    assert_equal "dhh/app:missing", @config.absolute_image

    config = Kamal::Configuration.new(@deploy.tap { |c| c[:registry].merge!({ "server" => "ghcr.io" }) })
    assert_equal "ghcr.io/dhh/app:missing", config.absolute_image
  end

  test "service with version" do
    assert_equal "app-missing", @config.service_with_version
  end

  test "hosts required for all roles" do
    # Empty server list for implied web role
    assert_raises(Kamal::ConfigurationError) do
      Kamal::Configuration.new @deploy.merge(servers: [])
    end

    # Empty server list
    assert_raises(Kamal::ConfigurationError) do
      Kamal::Configuration.new @deploy.merge(servers: { "web" => [] })
    end

    # Missing hosts key
    assert_raises(Kamal::ConfigurationError) do
      Kamal::Configuration.new @deploy.merge(servers: { "web" => {} })
    end

    # Empty hosts list
    assert_raises(Kamal::ConfigurationError) do
      Kamal::Configuration.new @deploy.merge(servers: { "web" => { "hosts" => [] } })
    end

    # Nil hosts
    assert_raises(Kamal::ConfigurationError) do
      Kamal::Configuration.new @deploy.merge(servers: { "web" => { "hosts" => nil } })
    end

    # One role with hosts, one without
    assert_raises(Kamal::ConfigurationError) do
      Kamal::Configuration.new @deploy.merge(servers: { "web" => %w[ web ], "workers" => { "hosts" => %w[ ] } })
    end
  end

  test "allow_empty_roles" do
    assert_silent do
      Kamal::Configuration.new @deploy.merge(servers: { "web" => %w[ web ], "workers" => { "hosts" => %w[ ] } }, allow_empty_roles: true)
    end

    assert_raises(Kamal::ConfigurationError) do
      Kamal::Configuration.new @deploy.merge(servers: { "web" => %w[], "workers" => { "hosts" => %w[] } }, allow_empty_roles: true)
    end
  end

  test "volume_args" do
    assert_equal [ "--volume", "/local/path:/container/path" ], @config.volume_args
  end

  test "logging args default" do
    assert_equal [ "--log-opt", "max-size=\"10m\"" ], @config.logging_args
  end

  test "logging args with configured options" do
    config = Kamal::Configuration.new(@deploy.tap { |c| c.merge!(logging: { "options" => { "max-size" => "100m", "max-file" => 5 } }) })
    assert_equal [ "--log-opt", "max-size=\"100m\"", "--log-opt", "max-file=\"5\"" ], config.logging_args
  end

  test "logging args with configured driver and options" do
    config = Kamal::Configuration.new(@deploy.tap { |c| c.merge!(logging: { "driver" => "local", "options" => { "max-size" => "100m", "max-file" => 5 } }) })
    assert_equal [ "--log-driver", "\"local\"", "--log-opt", "max-size=\"100m\"", "--log-opt", "max-file=\"5\"" ], config.logging_args
  end

  test "erb evaluation of yml config" do
    config = Kamal::Configuration.create_from config_file: Pathname.new(File.expand_path("fixtures/deploy.erb.yml", __dir__))
    assert_equal "my-user", config.registry.username
  end

  test "destination is loaded into env" do
    dest_config_file = Pathname.new(File.expand_path("fixtures/deploy_for_dest.yml", __dir__))

    config = Kamal::Configuration.create_from config_file: dest_config_file, destination: "world"
    assert_equal ENV["KAMAL_DESTINATION"], "world"
  end

  test "load_raw_config sets destination env for alias resolution path" do
    dest_config_file = Pathname.new(File.expand_path("fixtures/deploy_alias_needs_destination.yml", __dir__))

    ENV.delete("KAMAL_DESTINATION")

    assert_raises(RuntimeError, match: /destination missing/) do
      Kamal::Configuration.load_raw_config(config_file: dest_config_file)
    end

    raw = Kamal::Configuration.load_raw_config(config_file: dest_config_file, destination: "staging")
    assert_equal "staging", ENV["KAMAL_DESTINATION"]
    assert_equal "app exec --interactive --reuse \"bin/rails console\"", raw[:aliases]["console"]
  end

  test "destination yml config merge" do
    dest_config_file = Pathname.new(File.expand_path("fixtures/deploy_for_dest.yml", __dir__))

    config = Kamal::Configuration.create_from config_file: dest_config_file, destination: "world"
    assert_equal "1.1.1.1", config.all_hosts.first

    config = Kamal::Configuration.create_from config_file: dest_config_file, destination: "mars"
    assert_equal "1.1.1.3", config.all_hosts.first
  end

  test "destination yml config file missing" do
    dest_config_file = Pathname.new(File.expand_path("fixtures/deploy_for_dest.yml", __dir__))

    assert_raises(RuntimeError) do
      config = Kamal::Configuration.create_from config_file: dest_config_file, destination: "missing"
    end
  end

  test "destination required" do
    dest_config_file = Pathname.new(File.expand_path("fixtures/deploy_for_required_dest.yml", __dir__))

    assert_raises(ArgumentError, "You must specify a destination") do
      config = Kamal::Configuration.create_from config_file: dest_config_file
    end

    assert_nothing_raised do
      config = Kamal::Configuration.create_from config_file: dest_config_file, destination: "world"
    end
  end

  test "to_h" do
    expected_config = \
      { roles: [ "web" ],
        hosts: [ "1.1.1.1", "1.1.1.2" ],
        primary_host: "1.1.1.1",
        version: "missing",
        repository: "dhh/app",
        absolute_image: "dhh/app:missing",
        service_with_version: "app-missing",
        ssh_options: { user: "root", port: 22, log_level: :fatal, keepalive: true, keepalive_interval: 30 },
        sshkit: {},
        volume_args: [ "--volume", "/local/path:/container/path" ],
        builder: { "arch" => "amd64" },
        logging: [ "--log-opt", "max-size=\"10m\"" ] }

    assert_equal expected_config, @config.to_h
  end

  test "min version is lower" do
    config = Kamal::Configuration.new(@deploy.tap { |c| c.merge!(minimum_version: "0.0.1") })
    assert_equal "0.0.1", config.minimum_version
  end

  test "min version is equal" do
    config = Kamal::Configuration.new(@deploy.tap { |c| c.merge!(minimum_version: Kamal::VERSION) })
    assert_equal Kamal::VERSION, config.minimum_version
  end

  test "min version is higher" do
    assert_raises(Kamal::ConfigurationError) do
      Kamal::Configuration.new(@deploy.tap { |c| c.merge!(minimum_version: "10000.0.0") })
    end
  end

  test "run directory" do
    config = Kamal::Configuration.new(@deploy)
    assert_equal ".kamal", config.run_directory
  end

  test "asset path" do
    assert_nil @config.asset_path
    assert_equal "foo", Kamal::Configuration.new(@deploy.merge!(asset_path: "foo")).asset_path
  end

  test "primary role" do
    assert_equal "web", @config.primary_role.name

    config = Kamal::Configuration.new(@deploy_with_roles.deep_merge({
      servers: { "alternate_web" => { "hosts" => [ "1.1.1.4", "1.1.1.5" ] } },
      primary_role: "alternate_web" }))


    assert_equal "alternate_web", config.primary_role.name
    assert_equal "1.1.1.4", config.primary_host
    assert config.role(:alternate_web).primary?
    assert config.role(:alternate_web).running_proxy?
  end

  test "primary role missing" do
    error = assert_raises(Kamal::ConfigurationError) do
      Kamal::Configuration.new(@deploy.merge(primary_role: "bar"))
    end
    assert_match /bar isn't defined/, error.message
  end

  test "retain_containers" do
    assert_equal 5, @config.retain_containers
    config = Kamal::Configuration.new(@deploy_with_roles.merge(retain_containers: 2))
    assert_equal 2, config.retain_containers

    assert_raises(Kamal::ConfigurationError) { Kamal::Configuration.new(@deploy_with_roles.merge(retain_containers: 0)) }
  end

  test "extensions" do
    dest_config_file = Pathname.new(File.expand_path("fixtures/deploy_with_extensions.yml", __dir__))

    config = Kamal::Configuration.create_from config_file: dest_config_file
    assert_equal config.role(:web_tokyo).running_proxy?, true
    assert_equal config.role(:web_chicago).running_proxy?, true
  end

  test "traefik hooks raise error" do
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        FileUtils.mkdir_p ".kamal/hooks"
        FileUtils.touch ".kamal/hooks/post-traefik-reboot"
        FileUtils.touch ".kamal/hooks/pre-traefik-reboot"
        exception = assert_raises(Kamal::ConfigurationError) do
          Kamal::Configuration.new(@deploy)
        end
        assert_equal "Found pre-traefik-reboot, post-traefik-reboot, these should be renamed to (pre|post)-proxy-reboot", exception.message
      end
    end
  end

  test "proxy ssl roles with no host" do
    @deploy_with_roles[:servers]["workers"]["proxy"] = { "ssl" => true }

    exception = assert_raises(Kamal::ConfigurationError) do
      Kamal::Configuration.new(@deploy_with_roles)
    end

    assert_equal "servers/workers/proxy: Must set a host to enable automatic SSL", exception.message
  end

  test "proxy ssl roles with multiple servers" do
    @deploy_with_roles[:servers]["workers"]["proxy"] = { "ssl" => true, "host" => "foo.example.com" }

    exception = assert_raises(Kamal::ConfigurationError) do
      Kamal::Configuration.new(@deploy_with_roles)
    end

    assert_equal "SSL is only supported on a single server unless you provide custom certificates or a loadbalancer, found 2 servers for role workers", exception.message
  end

  test "loadbalancer" do
    config = Kamal::Configuration.create_from(config_file: Pathname.new("test/fixtures/deploy_with_loadbalancer.yml"))

    assert_equal [ "lb.example.com" ], config.loadbalancer_hosts
    assert_equal [ "1.1.1.1", "1.1.1.2", "1.1.1.3", "lb.example.com" ], config.all_hosts
    assert_equal [ "1.1.1.1", "1.1.1.2", "lb.example.com" ], config.proxy_hosts
    assert_equal [ "1.1.1.1", "1.1.1.2", "1.1.1.3" ], config.app_hosts
  end

  test "loadbalancer host used by a role" do
    @deploy_with_roles[:proxy] = { "loadbalancer" => "1.1.1.3" }

    exception = assert_raises(Kamal::ConfigurationError) { Kamal::Configuration.new(@deploy_with_roles) }
    assert_equal "Loadbalancer hosts can't also be used by a role or an accessory: 1.1.1.3", exception.message
  end

  test "loadbalancers splitting reads and writes between data centers" do
    @deploy[:servers] = { "web" => [ { "1.1.1.1" => "ams" }, { "1.1.1.2" => "ams" }, { "1.1.1.3" => [ "chi" ] } ] }
    @deploy[:proxy] = { "loadbalancer" => { "hosts" => [ { "lb-ams" => "ams" }, { "lb-chi" => "chi" }, "lb-any" ], "writers" => "ams" } }

    config = Kamal::Configuration.new(@deploy)
    web = config.role(:web)

    assert_equal [ "lb-ams", "lb-chi", "lb-any" ], config.loadbalancer_hosts
    assert_equal [ [ "1.1.1.1", "1.1.1.2" ], [] ], config.loadbalancer.targets(web, "lb-ams"), "The writers serve the reads in their own data center"
    assert_equal [ [ "1.1.1.1", "1.1.1.2" ], [ "1.1.1.3" ] ], config.loadbalancer.targets(web, "lb-chi")
    assert_equal [ [ "1.1.1.1", "1.1.1.2" ], [ "1.1.1.3" ] ], config.loadbalancer.targets(web, "lb-any"), "Untagged loadbalancers read from all the other servers"
  end

  test "loadbalancer targets drop the SSH user and port and bracket IPv6 addresses" do
    @deploy[:servers] = [ "1.1.1.1:2222", "deploy@app.example.com", "[2001:db8::1]", "2001:db8::2" ]
    @deploy[:proxy] = { "loadbalancer" => "lb1" }

    config = Kamal::Configuration.new(@deploy)
    command = Kamal::Commands::App.new(config, role: config.role(:web), host: "lb1").loadbalancer_deploy.join(" ")

    assert_match "--target=\"1.1.1.1:80,app.example.com:80,[2001:db8::1]:80,[2001:db8::2]:80\"", command
  end

  test "loadbalancers without writers send everything to all servers" do
    @deploy[:servers] = [ "1.1.1.1", "1.1.1.2" ]
    @deploy[:proxy] = { "loadbalancer" => { "hosts" => [ "lb1", "lb2" ] } }

    config = Kamal::Configuration.new(@deploy)
    assert_equal [ [ "1.1.1.1", "1.1.1.2" ], [] ], config.loadbalancer.targets(config.role(:web), "lb2")
  end

  test "loadbalancer tagged with servers to read from but no writers" do
    @deploy[:servers] = [ { "1.1.1.1" => "ams" } ]
    @deploy[:proxy] = { "loadbalancer" => { "hosts" => [ { "lb-ams" => "ams" } ] } }

    exception = assert_raises(Kamal::ConfigurationError) { Kamal::Configuration.new(@deploy) }
    assert_equal "Loadbalancer hosts can only be tagged with the servers to read from when writers are set", exception.message
  end

  test "loadbalancer without hosts" do
    @deploy[:proxy] = { "loadbalancer" => { "hosts" => [] } }

    exception = assert_raises(Kamal::ConfigurationError) { Kamal::Configuration.new(@deploy) }
    assert_equal "A loadbalancer needs at least one host", exception.message
  end

  test "loadbalancer with an unpublished proxy" do
    @deploy[:servers] = [ "1.1.1.1" ]
    @deploy[:proxy] = { "loadbalancer" => "lb1", "run" => { "publish" => false } }

    exception = assert_raises(Kamal::ConfigurationError) { Kamal::Configuration.new(@deploy) }
    assert_equal "The proxy must publish its ports for the loadbalancer to reach it, found publish: false on 1.1.1.1", exception.message
  end

  test "loadbalancer writers that no servers have" do
    @deploy[:servers] = [ { "1.1.1.1" => "ams" } ]
    @deploy[:proxy] = { "loadbalancer" => { "hosts" => [ { "lb-ams" => "ams" } ], "writers" => "amss" } }

    exception = assert_raises(Kamal::ConfigurationError) { Kamal::Configuration.new(@deploy) }
    assert_equal "No servers in role web are tagged amss for the loadbalancer writers", exception.message
  end

  test "loadbalancer tags that no servers have" do
    @deploy[:servers] = [ { "1.1.1.1" => "ams" } ]
    @deploy[:proxy] = { "loadbalancer" => { "hosts" => [ { "lb-ams" => "ams" }, { "lb-chi" => "chii" } ], "writers" => "ams" } }

    exception = assert_raises(Kamal::ConfigurationError) { Kamal::Configuration.new(@deploy) }
    assert_equal "No servers in the proxy roles are tagged chii for the loadbalancer", exception.message
  end

  test "loadbalancer with a proxy role only on the writers" do
    @deploy[:servers] = {
      "web" => [ { "1.1.1.1" => "ams" }, { "1.1.1.2" => "chi" } ],
      "admin" => { "hosts" => [ { "1.1.1.3" => "ams" } ], "proxy" => { "host" => "admin.example.com" } }
    }
    @deploy[:proxy] = { "host" => "app.example.com", "loadbalancer" => { "hosts" => [ { "lb-ams" => "ams" }, { "lb-chi" => "chi" } ], "writers" => "ams" } }

    config = Kamal::Configuration.new(@deploy)
    admin = config.role(:admin)

    assert_equal [ [ "1.1.1.3" ], [] ], config.loadbalancer.targets(admin, "lb-chi"), "Reads without local servers go to the writers"
  end

  test "loadbalancer with writers and an empty proxy role" do
    @deploy[:servers] = { "web" => [ { "1.1.1.1" => "ams" } ], "api" => { "hosts" => [], "proxy" => { "host" => "api.example.com" } } }
    @deploy[:allow_empty_roles] = true
    @deploy[:proxy] = { "loadbalancer" => { "hosts" => [ "lb1" ], "writers" => "ams" } }

    assert_equal [ "lb1" ], Kamal::Configuration.new(@deploy).loadbalancer_hosts
  end

  test "loadbalancer run options" do
    @deploy[:proxy] = {
      "run" => { "http_port" => 8080 },
      "loadbalancer" => { "hosts" => [ "lb1" ], "run" => { "options" => { "volume" => "lb-certs:/certificates" } } }
    }

    config = Kamal::Configuration.new(@deploy)
    assert_equal({ "volume" => "lb-certs:/certificates" }, config.proxy_run("lb1").run_config["options"])
    assert_equal 8080, config.proxy_run("lb1").http_port, "Merged over the proxy's run options"
    assert_equal 8080, config.proxy_run("1.1.1.1").http_port, "The app servers keep the proxy's run options"
    assert_match "--volume \"lb-certs:/certificates\"", Kamal::Commands::Proxy.new(config, host: "lb1").run.join(" ")
    assert_no_match "lb-certs", Kamal::Commands::Proxy.new(config, host: "1.1.1.1").run.join(" ")
  end

  test "loadbalancer without run options uses the proxy's" do
    @deploy[:proxy] = { "run" => { "http_port" => 8080 }, "loadbalancer" => "lb1" }

    assert_equal 8080, Kamal::Configuration.new(@deploy).proxy_run("lb1").http_port
  end

  test "loadbalancer with invalid run options" do
    @deploy[:proxy] = { "loadbalancer" => { "hosts" => [ "lb1" ], "run" => { "http_prot" => 8080 } } }

    exception = assert_raises(Kamal::ConfigurationError) { Kamal::Configuration.new(@deploy) }
    assert_equal "proxy/loadbalancer/run: unknown key: http_prot", exception.message
  end

  test "loadbalancer with an unpublished proxy of its own" do
    @deploy[:proxy] = { "loadbalancer" => { "hosts" => [ "lb1" ], "run" => { "publish" => false } } }

    exception = assert_raises(Kamal::ConfigurationError) { Kamal::Configuration.new(@deploy) }
    assert_equal "proxy/loadbalancer/run: The loadbalancer's proxy must publish its ports to receive requests", exception.message
  end

  test "invalid bind_ips in the proxy run options" do
    @deploy[:proxy] = { "run" => { "bind_ips" => [ "10.0.0.bogus" ] } }

    exception = assert_raises(Kamal::ConfigurationError) { Kamal::Configuration.new(@deploy) }
    assert_equal "proxy: Invalid publish IP address: 10.0.0.bogus", exception.message
  end

  test "bracketed IPv6 bind_ips in the proxy run options" do
    @deploy[:proxy] = { "run" => { "bind_ips" => [ "[::1]", "::1", "127.0.0.1" ] } }

    assert_match "--publish [::1]:80:80", Kamal::Commands::Proxy.new(Kamal::Configuration.new(@deploy), host: "1.1.1.1").run.join(" ")
  end

  test "loadbalancer falling back to an unpublished proxy run" do
    @deploy[:servers] = { "web" => { "hosts" => [ "1.1.1.1" ], "proxy" => { "run" => { "publish" => true } } } }
    @deploy[:proxy] = { "loadbalancer" => "lb1", "run" => { "publish" => false } }

    exception = assert_raises(Kamal::ConfigurationError) { Kamal::Configuration.new(@deploy) }
    assert_equal "The loadbalancer's proxy must publish its ports to receive requests, found publish: false on lb1", exception.message
  end

  test "invalid bind_ips in the loadbalancer run options" do
    @deploy[:proxy] = { "loadbalancer" => { "hosts" => [ "lb1" ], "run" => { "bind_ips" => [ "10.0.0.bogus" ] } } }

    exception = assert_raises(Kamal::ConfigurationError) { Kamal::Configuration.new(@deploy) }
    assert_equal "proxy/loadbalancer/run: Invalid publish IP address: 10.0.0.bogus", exception.message
  end

  test "loadbalancer run options setting ports without publishing" do
    @deploy[:proxy] = { "loadbalancer" => { "hosts" => [ "lb1" ], "run" => { "publish" => false, "http_port" => 8080 } } }

    exception = assert_raises(Kamal::ConfigurationError) { Kamal::Configuration.new(@deploy) }
    assert_equal "proxy/loadbalancer/run: Cannot set http_port, https_port or bind_ips when publish is false", exception.message
  end

  test "loadbalancer with invalid config" do
    @deploy[:proxy] = { "loadbalancer" => { "hosts" => [ "lb1" ], "writer" => "ams" } }

    exception = assert_raises(Kamal::ConfigurationError) { Kamal::Configuration.new(@deploy) }
    assert_equal "proxy/loadbalancer: unknown key: writer", exception.message
  end

  test "loadbalancer with proxy roles sharing a host" do
    @deploy_with_roles[:proxy] = { "loadbalancer" => "lb.example.com", "host" => "web.example.com" }
    @deploy_with_roles[:servers]["web"] = { "hosts" => [ "1.1.1.1" ] }
    @deploy_with_roles[:servers]["workers"] = { "hosts" => [ "1.1.1.1" ], "proxy" => { "host" => "workers.example.com" } }

    assert_equal [ "1.1.1.1", "lb.example.com" ], Kamal::Configuration.new(@deploy_with_roles).proxy_hosts
  end

  test "loadbalancer with proxy roles on different servers sharing a route" do
    @deploy_with_roles[:proxy] = { "loadbalancer" => "lb.example.com", "host" => "app.example.com" }
    @deploy_with_roles[:servers]["workers"] = { "hosts" => [ "1.1.1.3" ], "proxy" => true }

    exception = assert_raises(Kamal::ConfigurationError) { Kamal::Configuration.new(@deploy_with_roles) }
    assert_equal "Roles web, workers can't share the same host (app.example.com) and path prefix (/) behind a loadbalancer", exception.message
  end

  test "two proxy ssl roles with same host" do
    @deploy_with_roles[:servers]["web"] = { "hosts" => [ "1.1.1.1" ], "proxy" => { "ssl" => true, "host" => "foo.example.com" } }
    @deploy_with_roles[:servers]["workers"] = { "hosts" => [ "1.1.1.1" ], "proxy" => { "ssl" => true, "host" => "foo.example.com" } }

    exception = assert_raises(Kamal::ConfigurationError) do
      Kamal::Configuration.new(@deploy_with_roles)
    end

    assert_equal "Different roles can't share the same host for SSL: foo.example.com", exception.message
  end

  test "two proxy ssl roles with same host in a hosts array" do
    @deploy_with_roles[:servers]["web"] = { "hosts" => [ "1.1.1.1" ], "proxy" => { "ssl" => true, "hosts" => [ "foo.example.com", "bar.example.com" ] } }
    @deploy_with_roles[:servers]["workers"] = { "hosts" => [ "1.1.1.1" ], "proxy" => { "ssl" => true, "hosts" => [ "www.example.com", "foo.example.com" ] } }

    exception = assert_raises(Kamal::ConfigurationError) do
      Kamal::Configuration.new(@deploy_with_roles)
    end

    assert_equal "Different roles can't share the same host for SSL: foo.example.com", exception.message
  end

  test "hooks_output default is nil" do
    assert_nil @config.hooks_output_for("pre-deploy")
  end

  test "hooks_output global setting" do
    config = Kamal::Configuration.new(@deploy.merge(hooks_output: :verbose))
    assert_equal :verbose, config.hooks_output_for("pre-deploy")
    assert_equal :verbose, config.hooks_output_for("post-deploy")
  end

  test "hooks_output per-hook settings" do
    config = Kamal::Configuration.new(@deploy.merge(
      hooks_output: { "pre-deploy" => :verbose, "post-deploy" => :quiet }
    ))
    assert_equal :verbose, config.hooks_output_for("pre-deploy")
    assert_equal :quiet, config.hooks_output_for("post-deploy")
  end

  test "hooks_output per-hook returns nil for unconfigured hooks" do
    config = Kamal::Configuration.new(@deploy.merge(
      hooks_output: { "pre-deploy" => :verbose }
    ))
    assert_equal :verbose, config.hooks_output_for("pre-deploy")
    assert_nil config.hooks_output_for("post-deploy")
  end

  test "hooks_output invalid raises error" do
    error = assert_raises(Kamal::ConfigurationError) do
      Kamal::Configuration.new(@deploy.merge(hooks_output: :invalid))
    end
    assert_match /Invalid hooks_output 'invalid'/, error.message
  end

  test "hooks_output invalid per-hook raises error" do
    error = assert_raises(Kamal::ConfigurationError) do
      Kamal::Configuration.new(@deploy.merge(hooks_output: { "pre-deploy" => :invalid }))
    end
    assert_match /Invalid hooks_output 'invalid' for hook 'pre-deploy'/, error.message
  end
end
