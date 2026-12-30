#!/usr/bin/env ruby
require_relative "guard"

repo = "kmaurinjones/PowerWatch-macOS"
owner_id = 67940001
api = ["gh", "api", "--hostname", "github.com"]
action, number = ARGV
form = JSON.parse(STDIN.read)
abort "Expected a JSON object" unless form.is_a?(Hash)
method = "POST"
case action
when "issue"
  endpoint = "issues"
  fields = %w[title body]
when "pr"
  endpoint = "pulls"
  fields = %w[title body head]
when "protect-main", "actions-off"
  fields = []
when "comment", "edit", "review", "edit-comment", "ready", "merge"
  abort "Expected a positive number" unless number&.match?(/\A[1-9][0-9]*\z/)
  fields = %w[body]
  case action
  when "ready"
    fields = []
  when "merge"
    fields = %w[sha]
    abort "Expected the reviewed commit SHA" unless form["sha"].to_s.match?(/\A[0-9a-f]{40}\z/)
  when "comment"
    endpoint = "issues/#{number}/comments"
  when "edit"
    endpoint = "issues/#{number}"
    fields << "title"
    method = "PATCH"
  when "edit-comment"
    endpoint = "issues/comments/#{number}"
    method = "PATCH"
  when "review"
    endpoint = "pulls/#{number}/reviews"
  end
else
  abort "Unknown publishing action"
end
abort "Invalid fields" unless form.keys.sort == fields.sort && fields.all? { |k| form[k].is_a?(String) && !form[k].strip.empty? }
check(JSON.generate(form))
exit if ENV["POWERWATCH_CHECK_ONLY"] == "1"

if %w[pr ready merge protect-main actions-off].include?(action)
  id, status = Open3.capture2(*api, "user", "--jq", ".id")
  abort "Cannot verify GitHub account" unless status.success? && id.strip.match?(/\A[1-9][0-9]*\z/)
  owner = id.to_i == owner_id
  abort "Owner access required" unless owner || action == "pr"
  case action
  when "ready", "merge"
    raw, status = Open3.capture2(*api, "repos/#{repo}/pulls/#{number}")
    abort "Cannot read PR" unless status.success?
    pr = JSON.parse(raw)
    abort "Expected an open PR into main" unless pr["state"] == "open" && pr.dig("base", "ref") == "main"
    check(JSON.generate(pr.values_at("title", "body") + [pr.dig("head", "ref")]))
    if action == "ready"
      abort "Expected an owner draft" unless pr.dig("user", "id") == owner_id && pr["draft"]
      _, status = Open3.capture2("gh", "pr", "ready", number, "--repo", "github.com/#{repo}")
      abort "Check GitHub for delivery before retrying" unless status.success?
      puts "https://github.com/#{repo}/pull/#{number}"
      exit
    end
    abort "Draft or unreviewed revision" if pr["draft"] || pr.dig("head", "sha") != form["sha"]
    _, status = Open3.capture2("gh", "pr", "merge", number, "--repo", "github.com/#{repo}", "--merge",
      "--match-head-commit", form.fetch("sha"), "--author-email", "#{owner_id}+kmaurinjones@users.noreply.github.com",
      "--subject", "Merge PowerWatch PR ##{number}", "--body", "")
    abort "Check GitHub for delivery before retrying" unless status.success?
    puts "https://github.com/#{repo}/pull/#{number}"
    exit
  when "protect-main"
    endpoint = "rulesets"
    form = {
      name: "Require pull requests on main", target: "branch", enforcement: "active",
      conditions: {ref_name: {include: ["refs/heads/main"], exclude: []}},
      rules: [{type: "deletion"}, {type: "non_fast_forward"}, {type: "pull_request", parameters: {
        required_approving_review_count: 0, dismiss_stale_reviews_on_push: true,
        require_code_owner_review: false, require_last_push_approval: false,
        required_review_thread_resolution: true
      }}]
    }
  when "actions-off"
    method = "PUT"
    endpoint = "actions/permissions"
    form = {enabled: false}
  when "pr"
    form["base"] = "main"
    form["draft"] = !owner
  end
end
form["event"] = "COMMENT" if action == "review"
payload = JSON.generate(form)
check(payload)
out, status = Open3.capture2(*api, "-X", method, "repos/#{repo}/#{endpoint}",
  "--input", "-", "--jq", ".html_url // .sha // .id", stdin_data: payload)
abort "Check GitHub for delivery before retrying" unless status.success?
puts out
