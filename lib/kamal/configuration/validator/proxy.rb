class Kamal::Configuration::Validator::Proxy < Kamal::Configuration::Validator
  def validate!
    unless config.nil?
      super

      if config["host"].blank? && config["hosts"].blank? && config["ssl"]
        error "Must set a host to enable automatic SSL"
      end

      if (config.keys & [ "host", "hosts" ]).size > 1
        error "Specify one of 'host' or 'hosts', not both"
      end

      if config.key?("loadbalancer")
        if context != "proxy"
          error "A loadbalancer can only be set in the top level proxy config"
        end

        if config["ssl"].is_a?(Hash)
          error "Custom SSL certificates are not supported with a loadbalancer"
        end
      end

      if config["ssl"].is_a?(Hash)
        if config["ssl"]["certificate_pem"].present? && config["ssl"]["private_key_pem"].blank?
          error "Missing private_key_pem setting (required when certificate_pem is present)"
        end

        if config["ssl"]["private_key_pem"].present? && config["ssl"]["certificate_pem"].blank?
          error "Missing certificate_pem setting (required when private_key_pem is present)"
        end
      end

      if run_config = config["run"]
        validate_run! run_config
      end

      if config["loadbalancer"].is_a?(Hash) && (loadbalancer_run_config = config["loadbalancer"]["run"])
        with_context("loadbalancer/run") do
          validate_run! loadbalancer_run_config

          if loadbalancer_run_config["publish"] == false
            error "The loadbalancer's proxy must publish its ports to receive requests"
          end
        end
      end
    end
  end

  private
    def validate_run!(run_config)
      if run_config["bind_ips"].present?
        ensure_valid_bind_ips(run_config["bind_ips"])
      end

      if run_config["publish"] == false
        if run_config["bind_ips"].present? || run_config["http_port"].present? || run_config["https_port"].present?
          error "Cannot set http_port, https_port or bind_ips when publish is false"
        end
      end
    end

    def ensure_valid_bind_ips(bind_ips)
      bind_ips.present? && bind_ips.each do |ip|
        next if ip =~ Resolv::IPv4::Regex || ip.to_s.sub(/\A\[(.*)\]\z/, '\1') =~ Resolv::IPv6::Regex
        error "Invalid publish IP address: #{ip}"
      end
    end
end
