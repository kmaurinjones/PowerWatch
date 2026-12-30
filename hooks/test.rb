require "open3"
require "json"
require "tmpdir"

def expect(success, *command, input:)
  out, err, status = Open3.capture3({"POWERWATCH_CHECK_ONLY"=>"1"}, *command, stdin_data: input)
  raise "Unexpected status #{status.exitstatus}" unless status.exitstatus == (success ? 0 : 2)
  raise "Leaked test input" if (out + err).include?("private-fixture")
end

safe = "Fix the battery readout"
personal = "private-fixture@" + "gmail" + ".com"
expect(false, "ruby", "hooks/guard.rb", "scan", input: personal)
expect(false, "ruby", "hooks/publish.rb", "issue", input: JSON.generate(title: safe, body: personal))
expect(true, "ruby", "hooks/guard.rb", "scan", input: "123+example@users.noreply.github.com")
["claude", "chatgpt", "codex", "chat.openai", "codex.openai"].each do |name|
  host = name + (name == "claude" ? ".ai" : ".com")
  link = name == "codex" ? name + "://threads/private-fixture" : "https://#{host}/code/private-fixture"
  [link, link.upcase, link.gsub(".", "%252E"), link.gsub(".", "&#46;")].each do |bad|
    expect(false, "ruby", "hooks/guard.rb", "scan", input: bad)
    expect(false, "ruby", "hooks/publish.rb", "issue", input: JSON.generate(title: safe, body: bad))
    expect(false, "ruby", "hooks/publish.rb", "pr", input: JSON.generate(title: bad, body: safe, head: "feature"))
  end
end
%w[comment review edit-comment].each do |cmd|
  expect(true, "ruby", "hooks/publish.rb", cmd, "1", input: JSON.generate(body: safe))
end
expect(true, "ruby", "hooks/publish.rb", "issue", input: JSON.generate(title: safe, body: safe))
expect(false, "ruby", "hooks/guard.rb", "agent", input: JSON.generate(tool_name: "Bash", tool_input: {command: "gh pr create -F file"}))
expect(false, "ruby", "hooks/guard.rb", "agent", input: JSON.generate(tool_name: "mcp__github__create_issue", tool_input: {title: safe}))
expect(true, "ruby", "hooks/guard.rb", "agent", input: JSON.generate(tool_name: "Bash", tool_input: {command: "swift build"}))
# Exercise the publisher's identity checks without contacting GitHub.
fake = <<~'RUBY'
  require "open3"
  ENV["PATH"] = ""
  def Open3.capture2(*args, stdin_data: nil)
    ok = Struct.new(:success?).new(true)
    return [ENV.fetch("ACTOR"), ok] if args.include?("user")
    if args[1..2] == %w[pr merge]
      raise unless args.fetch(args.index("--author-email")+1) == "67940001+kmaurinjones@users.noreply.github.com"
      raise unless args.fetch(args.index("--match-head-commit")+1) == "a"*40
      return ["", ok]
    end
    if args[1..2] == %w[pr ready]
      raise unless args[3..-1] == %w[4 --repo github.com/kmaurinjones/PowerWatch]
      return ["", ok]
    end
    return [stdin_data, ok] if stdin_data
    [JSON.generate(user: {id: Integer(ENV.fetch("AUTHOR"))}, state: "open", draft: ENV["READY"] != "1",
                   title: "Example", body: ENV.fetch("BODY"), base: {ref: "main"}, head: {ref: "feature", sha: "a"*40}), ok]
  end
  load "hooks/publish.rb"
RUBY
owner = "67940001"
form = {title: safe, body: safe, head: "feature"}
[owner, "1", "unknown"].each do |actor|
  env = {"ACTOR"=>actor, "POWERWATCH_CHECK_ONLY"=>nil}
  out, err, result = Open3.capture3(env, RbConfig.ruby, "-e", fake, "pr", stdin_data: JSON.generate(form))
  raise err unless actor == "unknown" || result.success?
  if actor == "unknown"
    raise unless result.exitstatus == 1 && out.empty?
  else
    raise unless JSON.parse(out).fetch("draft") == (actor != owner)
  end
end
out, _, result = Open3.capture3({"POWERWATCH_CHECK_ONLY"=>"1"}, "ruby", "hooks/publish.rb", "pr", stdin_data: JSON.generate(form.merge(draft: false)))
raise unless result.exitstatus == 1 && out.empty?
[[owner,owner,safe,0], ["1",owner,safe,1], [owner,"1",safe,1], [owner,owner,"codex"+"://threads/private-fixture",2]].each do |actor,author,body,code|
  env = {"ACTOR"=>actor, "AUTHOR"=>author, "BODY"=>body, "POWERWATCH_CHECK_ONLY"=>nil}
  out, err, result = Open3.capture3(env, RbConfig.ruby, "-e", fake, "ready", "4", stdin_data: "{}")
  raise unless result.exitstatus == code && !(out+err).include?("private-fixture")
end
env = {"ACTOR"=>owner, "AUTHOR"=>owner, "BODY"=>safe, "POWERWATCH_CHECK_ONLY"=>nil}
[[nil,"a",1], ["1","b",1], ["1","a",0]].each do |ready,sha,code|
  out, _, result = Open3.capture3(env.merge("READY"=>ready), RbConfig.ruby, "-e", fake, "merge", "4", stdin_data: JSON.generate(sha: sha*40))
  raise unless result.exitstatus == code
  raise if code == 0 && !out.include?("/pull/4")
end
%w[protect-main actions-off].each do |action|
  out, _, result = Open3.capture3(env, RbConfig.ruby, "-e", fake, action, stdin_data: "{}")
  raise unless result.success?
  settings = JSON.parse(out)
  raise unless action == "actions-off" ? settings == {"enabled"=>false} : settings.dig("rules",2,"parameters","required_review_thread_resolution")
end
Dir.mktmpdir do |dir|
  FileUtils.cp_r(%w[hooks .gitattributes], dir)
  %w[.claude/settings.json .github/womm.yml].each do |path|
    FileUtils.mkdir_p(File.join(dir, File.dirname(path)))
    FileUtils.cp(path, File.join(dir, path))
  end
  Dir.chdir(dir) do
    env = ENV.keys.grep(/\AGIT_/).to_h { |key| [key, nil] }
    env.merge!("GIT_CONFIG_GLOBAL"=>File::NULL, "GIT_CONFIG_NOSYSTEM"=>"1")
    run = lambda do |*args, blocked: false|
      out, err, status = Open3.capture3(env, "git", *args)
      raise "Git #{args.first} guard failed" unless blocked ? (!status.success? && err.include?("Blocked possible AI")) : status.success?
      raise "Leaked fixture" if err.include?("private-fixture")
      out
    end
    run.call("init", "-q")
    run.call("config", "user.name", "Fixture")
    run.call("config", "user.email", "123+example@users.noreply.github.com")
    file = "notes.md"
    link = "https://claude" + ".ai/code/private-fixture"
    File.write(file, link)
    run.call("add", file, ".claude/settings.json", ".github/womm.yml")
    run.call("commit", "-qm", "Fixture from before hook setup")
    run.call("init", "--bare", "-q", "remote.git")
    run.call("add", ".gitattributes")
    raise unless system(env, "ruby", "hooks/guard.rb", "install")
    run.call("push", "./remote.git", "HEAD:refs/heads/main", blocked: true)
    bytes = "Original bytes\r\n\x00\xFF".b
    File.binwrite(file, bytes)
    run.call("commit", "-qm", safe, blocked: true)
    run.call("add", file)
    run.call("commit", "-qm", link, blocked: true)
    run.call("commit", "-qm", safe)
    [link, "https://chatgpt" + ".com/codex/tasks/private-fixture", "codex" + "://threads/private-fixture"].each do |bad|
      File.write(file, bad)
      run.call("add", file, blocked: true)
      raise unless run.call("show", ":" + file).b == bytes
    end
  end
end
puts "Offline publication checks passed."
