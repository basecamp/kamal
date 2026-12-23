require_relative "integration_test"

class LoadbalancerTest < IntegrationTest
  setup do
    @app = "app_with_loadbalancer"
  end

  teardown do
    docker_compose "--profile vm4 down -t 0"
  end

  test "deploy behind a loadbalancer" do
    kamal :deploy
    version = latest_app_version

    assert_equal version, loadbalancer_get("/version")

    assert_equal [ vm2 ], served_by
    assert_equal [ vm1 ], served_by(method: "POST")

    assert_equal "404", loadbalancer_status("/version", host: "unknown.example.com")

    kamal :app, :maintenance
    assert_equal "503", loadbalancer_status("/version")
    assert_match "Custom Maintenance Page", loadbalancer_get("/version")

    kamal :app, :live
    assert_equal "200", loadbalancer_status("/version")

    second_version = update_app_rev
    kamal :redeploy
    assert_equal second_version, loadbalancer_get("/version")

    kamal :app, :stop, "--hosts", vm2
    sleep 3
    assert_equal [ vm1 ], served_by
  end

  test "deploy behind loadbalancers in two data centers" do
    start_vm4

    kamal :deploy, "-d", "loadbalancers"
    version = latest_app_version

    assert_equal version, loadbalancer_get("/version", loadbalancer: "vm3")
    assert_equal version, loadbalancer_get("/version", loadbalancer: "vm4")
    assert_equal [ vm1 ], served_by(loadbalancer: "vm3")
    assert_equal [ vm2 ], served_by(loadbalancer: "vm4")
    assert_equal [ vm1 ], served_by(method: "POST", loadbalancer: "vm3")
    assert_equal [ vm1 ], served_by(method: "POST", loadbalancer: "vm4")

    %w[ vm3 vm4 ].each do |loadbalancer|
      assert_match %("acme_cache_path":"/certificates"), proxy_state(loadbalancer)
      assert_match "/certificates", docker_compose("exec #{loadbalancer} docker inspect kamal-proxy --format '{{json .Mounts}}'", capture: true)
    end
    assert_match %("tls_enabled":false), proxy_state("vm1")
    assert_no_match %("acme_cache_path":"/certificates"), proxy_state("vm1")

    kamal :app, :maintenance, "-d", "loadbalancers"
    assert_equal [ "503", "503" ], %w[ vm3 vm4 ].map { |loadbalancer| loadbalancer_status("/version", loadbalancer: loadbalancer) }

    kamal :app, :live, "-d", "loadbalancers"
    assert_equal [ "200", "200" ], %w[ vm3 vm4 ].map { |loadbalancer| loadbalancer_status("/version", loadbalancer: loadbalancer) }

    second_version = update_app_rev
    kamal :redeploy, "-d", "loadbalancers"
    assert_equal second_version, loadbalancer_get("/version", loadbalancer: "vm3")
    assert_equal second_version, loadbalancer_get("/version", loadbalancer: "vm4")

    kamal :app, :stop, "-d", "loadbalancers", "--hosts", vm2
    sleep 3
    assert_equal [ vm1 ], served_by(loadbalancer: "vm4")
  end

  private
    def start_vm4
      docker_compose "--profile vm4 up -d vm4"
      wait_for_healthy
    end

    def proxy_state(host)
      docker_compose("exec #{host} docker exec kamal-proxy cat /home/kamal-proxy/.config/kamal-proxy/kamal-proxy.state", capture: true)
    end

    def served_by(method: "GET", loadbalancer: "vm3")
      10.times.map { loadbalancer_get("/host", method: method, loadbalancer: loadbalancer).sub(/-\h+\z/, "") }.uniq
    end

    def vm1
      @vm1 ||= deployer_exec("getent hosts vm1", capture: true).split.first
    end

    def vm2
      @vm2 ||= deployer_exec("getent hosts vm2", capture: true).split.first
    end

    def loadbalancer_get(path, host: "localhost", method: "GET", loadbalancer: "vm3")
      deployer_exec("curl -s -X #{method} -H 'Host: #{host}' http://#{loadbalancer}#{path}", capture: true).strip
    end

    def loadbalancer_status(path, host: "localhost", loadbalancer: "vm3")
      deployer_exec("curl -s -o /dev/null -w '%{http_code}' -H 'Host: #{host}' http://#{loadbalancer}#{path}", capture: true).strip
    end
end
