# The versions of a role's containers on a host, newest first.
class Kamal::Cli::App::VersionHistory
  # Added by Kamal::Cli::App::Boot when the version being booted already has a container
  REPLACED_SUFFIX = /_replaced_\h{16}\z/

  # Versions with a container we can roll back to. Replaced containers are left out,
  # as there is no image tagged with their name.
  attr_reader :available

  def initialize(container_versions, running_version: nil)
    @available = container_versions.grep_v(REPLACED_SUFFIX)
    @versions = container_versions.map { |version| without_replaced_suffix(version) }.uniq
    # If nothing is running, assume the newest container is the one that has gone down
    @current_position = position(without_replaced_suffix(running_version.to_s)) || 0
  end

  def older_than_current?(version)
    position(version)&.> current_position
  end

  def newer_than_current?(version)
    position(version)&.< current_position
  end

  private
    attr_reader :versions, :current_position

    def position(version)
      versions.index(version)
    end

    def without_replaced_suffix(version)
      version.sub(REPLACED_SUFFIX, "")
    end
end
