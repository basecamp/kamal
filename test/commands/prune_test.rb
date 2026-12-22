require "test_helper"
require "open3"

class CommandsPruneTest < ActiveSupport::TestCase
  setup do
    @config = {
      service: "app", image: "dhh/app", registry: { "username" => "dhh", "password" => "secret" }, servers: [ "1.1.1.1" ],
      builder: { "arch" => "amd64" }
    }
  end

  test "dangling images" do
    assert_equal \
      "docker image prune --force --filter label=service=app",
      new_command.dangling_images.join(" ")
  end

  test "tagged images" do
    assert_equal \
      "docker image ls --filter label=service=app --format '{{.ID}} {{.Repository}}:{{.Tag}}' | grep -v -w \"$(docker container ls -a --format '{{.Image}}\\|' --filter label=service=app | tr -d '\\n')dhh/app:<none>\\|[^ ]*:latest\\(-[^ ]*\\)\\?$\" | while read image tag; do docker rmi $tag; done",
      new_command.tagged_images.join(" ")
  end

  test "tagged images with destination" do
    @destination = "staging"

    assert_equal \
      "docker image ls --filter label=service=app --format '{{.ID}} {{.Repository}}:{{.Tag}}' | grep -v -w \"$(docker container ls -a --format '{{.Image}}\\|' --filter label=service=app | tr -d '\\n')dhh/app:<none>\\|[^ ]*:latest\\(-[^ ]*\\)\\?$\" | while read image tag; do docker rmi $tag; done",
      new_command.tagged_images.join(" ")
  end

  test "app containers" do
    assert_equal \
      "docker ps -a --filter label=service=app --filter label=destination= --filter status=created --filter status=exited --filter status=dead --format '{{.ID}} {{.Label \"role\"}}' | awk '++seen[$2] > 5 { print $1 }' | while read container_id; do docker rm $container_id; done",
      new_command.app_containers(retain: 5).join(" ")

    assert_equal \
      "docker ps -a --filter label=service=app --filter label=destination= --filter status=created --filter status=exited --filter status=dead --format '{{.ID}} {{.Label \"role\"}}' | awk '++seen[$2] > 3 { print $1 }' | while read container_id; do docker rm $container_id; done",
      new_command.app_containers(retain: 3).join(" ")
  end

  test "app containers with destination" do
    @destination = "staging"

    assert_equal \
      "docker ps -a --filter label=service=app --filter label=destination=staging --filter status=created --filter status=exited --filter status=dead --format '{{.ID}} {{.Label \"role\"}}' | awk '++seen[$2] > 5 { print $1 }' | while read container_id; do docker rm $container_id; done",
      new_command.app_containers(retain: 5).join(" ")
  end

  test "app containers are retained per role" do
    containers = 3.times.flat_map { |i| [ "web#{i} web", "jobs#{i} jobs" ] }.join("\n")
    filter = new_command.app_containers(retain: 2).join(" ").split(" | ")[1]

    assert_equal "web2\njobs2\n", Open3.capture2(filter, stdin_data: containers).first
  end

  private
    def new_command
      Kamal::Commands::Prune.new(Kamal::Configuration.new(@config, destination: @destination, version: "123"))
    end
end
