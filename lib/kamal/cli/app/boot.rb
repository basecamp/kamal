class Kamal::Cli::App::Boot
  attr_reader :host, :role, :version, :barrier, :sshkit
  delegate :execute, :capture_with_info, :capture_with_pretty_json, :info, :error, :upload!, to: :sshkit
  delegate :assets?, :running_proxy?, to: :role

  def initialize(host, role, sshkit, version, barrier)
    @host = host
    @role = role
    @version = version
    @barrier = barrier
    @sshkit = sshkit
  end

  def run
    old_version = old_version_renamed_if_clashing

    wait_at_barrier if queuer?

    begin
      start_new_version
    rescue => e
      close_barrier if gatekeeper?
      if lost_proxy_deploy?(e)
        stop_unproxied_version(old_version)
      else
        stop_new_version
      end
      raise
    end

    release_barrier if gatekeeper?

    if old_version
      stop_old_version(old_version)
    end
  end

  private
    def old_version_renamed_if_clashing
      if capture_with_info(*app.container_id_for_version(version), raise_on_non_zero_exit: false).present?
        renamed_version = "#{version}_replaced_#{SecureRandom.hex(8)}"
        info "Renaming container #{version} to #{renamed_version} as already deployed on #{host}"
        audit("Renaming container #{version} to #{renamed_version}")
        execute *app.rename_container(version: version, new_version: renamed_version)
      end

      capture_with_info(*app.current_running_version, raise_on_non_zero_exit: false).strip.presence
    end

    def start_new_version
      audit "Booted app version #{version}"
      hostname = "#{host.to_s[0...51].chomp(".")}-#{SecureRandom.hex(6)}"

      execute *app.ensure_env_directory
      upload! role.secrets_io(host), role.secrets_path, mode: "0600"

      execute *app.run(hostname: hostname)
      if running_proxy?
        endpoint = capture_with_info(*app.container_id_for_version(version)).strip
        raise Kamal::Cli::BootError, "Failed to get endpoint for #{role} on #{host}, did the container boot?" if endpoint.empty?
        @proxy_target = endpoint
        execute *app.deploy(target: endpoint)
      else
        Kamal::Cli::Healthcheck::Poller.wait_for_healthy { capture_with_info(*app.status(version: version)) }
      end
    rescue => e
      error "Failed to boot #{role} on #{host}"
      raise e
    end

    def stop_new_version
      execute *app.stop(version: version), raise_on_non_zero_exit: false
    end

    def stop_old_version(version)
      execute *app.stop(version: version), raise_on_non_zero_exit: false
      execute *app.clean_up_assets if assets?
      execute *app.clean_up_error_pages if KAMAL.config.error_pages_path
    end

    # Losing the connection doesn't cancel the deploy in kamal-proxy
    def lost_proxy_deploy?(error)
      @proxy_target && !error.is_a?(SSHKit::Command::Failed)
    end

    # kamal-proxy can switch to the new container even while we are stopping it, so wait for the outcome first.
    # Only one version may keep running, or the next deploy could stop the proxied one as stale.
    def stop_unproxied_version(old_version)
      info "Lost the connection to #{host} while deploying #{role}, waiting for kamal-proxy to finish..."

      case proxy_switched?
      when true
        info "kamal-proxy switched to the new #{role} container on #{host}, keeping it"
        if old_version
          sleep KAMAL.config.drain_timeout # kamal-proxy may still be draining it
          stop_old_version(old_version)
        end
      when false
        stop_new_version
      else
        error "Could not check where kamal-proxy routes #{role} on #{host}, not stopping any containers"
      end
    rescue => e
      error "Could not stop the #{role} container kamal-proxy doesn't route to on #{host}: #{e.message}"
    end

    # Polls for the deploy timeout, after which kamal-proxy has given up too. Returns nil if it can't be reached.
    def proxy_switched?
      Kamal::Cli::Healthcheck::Poller.wait_for_healthy { proxy_routes_to_new_version? ? "healthy" : "not switched" }
      true
    rescue Kamal::Cli::Healthcheck::Error
      # The last check may have read the routes before a switch and answered after the timeout
      proxy_routes_to_new_version?
    end

    def proxy_routes_to_new_version?
      capture_with_info(*app.list_proxy_targets).include?(@proxy_target)
    rescue
      nil
    end

    def release_barrier
      if barrier.open
        info "First #{KAMAL.primary_role} container is healthy on #{host}, booting any other roles"
      end
    end

    def wait_at_barrier
      info "Waiting for the first healthy #{KAMAL.primary_role} container before booting #{role} on #{host}..."
      barrier.wait
      info "First #{KAMAL.primary_role} container is healthy, booting #{role} on #{host}..."
    rescue Kamal::Cli::Healthcheck::Error
      info "First #{KAMAL.primary_role} container is unhealthy, not booting #{role} on #{host}"
      raise
    end

    def close_barrier
      if barrier.close
        info "First #{KAMAL.primary_role} container is unhealthy on #{host}, not booting any other roles"
        begin
          error capture_with_info(*app.logs(container_id: app.container_id_for_version(version)))
          error capture_with_info(*app.container_health_log(version: version))
        rescue
          error "Could not fetch logs for #{version}"
        end
      end
    end

    def barrier_role?
      role == KAMAL.primary_role
    end

    def app
      @app ||= KAMAL.app(role: role, host: host)
    end

    def auditor
      @auditor = KAMAL.auditor(role: role)
    end

    def audit(message)
      execute *auditor.record(message), verbosity: :debug
    end

    def gatekeeper?
      barrier && barrier_role?
    end

    def queuer?
      barrier && !barrier_role?
    end
end
