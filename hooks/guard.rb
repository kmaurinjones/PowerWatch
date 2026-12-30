#!/usr/bin/env ruby
require "cgi"
require "json"
require "open3"

def check(text)
  text = text.dup.force_encoding("UTF-8").scrub
  5.times do
    decoded = CGI.unescapeHTML(CGI.unescape(text)).scrub
    decoded = decoded.gsub(/\\u([0-9a-f]{4})/i) { [$1.hex].pack("U").scrub }
    break if decoded == text
    text = decoded
  end
  text = text.unicode_normalize(:nfkc).downcase.gsub(/[\p{Cf}\s\\]/, "")
  if text.match?(/@(?:gmail|googlemail)[.]com/)
    warn "Blocked private email. Use your GitHub no-reply address."
    exit 2
  end
  if text.match?(%r{claude[.](ai|com)|chatgpt[.]com|(?:chat|codex)[.]openai[.]com|openai[.]com/codex|(?:claude(?:-code)?|chatgpt|codex):/|%[a-f0-9]{2}})
    warn "Blocked possible AI session address or opaque encoding. Remove it before publishing."
    exit 2
  end
end

def git(*args)
  out, status = Open3.capture2("git", *args, binmode: true)
  abort "Git inspection failed" unless status.success?
  out
end

def policy(rev)
  abort "WOMM must stay disabled" unless git("show", "#{rev}:.github/womm.yml") == "womm: false\n"
  settings = JSON.parse(git("show", "#{rev}:.claude/settings.json"))
  abort "Attribution must stay off" unless settings.fetch("attribution") == {"commit"=>"", "pr"=>"", "sessionUrl"=>false}
end

if $PROGRAM_NAME == __FILE__
  mode = File.basename($PROGRAM_NAME)
  mode = ARGV.fetch(0) if mode == "guard.rb"
  case mode
  when "install"
    abort "Run from the PowerWatch repository root" unless File.realpath(git("rev-parse", "--show-toplevel").strip) == File.dirname(__dir__)
    git("config", "--local", "core.hooksPath", "hooks")
    git("config", "--local", "filter.powerwatch.clean", "ruby hooks/guard.rb clean")
    git("config", "--local", "filter.powerwatch.smudge", "cat")
    git("config", "--local", "filter.powerwatch.required", "true")
    abort "Staging filter inactive" unless git("check-attr", "filter", "--", "README.md").strip == "README.md: filter: powerwatch"
  when "clean"
    data = STDIN.binmode.read
    check(data)
    STDOUT.binmode.write(data)
  when "agent"
    event = JSON.parse(STDIN.read)
    name = event.fetch("tool_name")
    args = event.fetch("tool_input")
    if name == "Bash"
      cmd = args.fetch("command")
      check(cmd)
      exit 0 unless cmd.match?(%r{\bgh\b[^\n;&|]*\b(?:issue|pr|api|repo\s+edit)\b|\b(?:curl|wget|http)\b[^\n]*github}i)
      exit 0 if cmd.match?(/\Agh (issue|pr) (view|list|status|diff|checks)\b[\w .\/,:#-]*\z/)
    else
      check(JSON.generate(args))
      exit 0 unless name.match?(/github|(?:issue|pr|pull_request|review|comment)(?:_|$)/i)
      exit 0 if name.match?(/__(?:github_)?(?:get|fetch|list|search|read|is|compare)_/i)
    end
    warn "Use ruby hooks/publish.rb for GitHub writes. Direct writes are blocked."
    exit 2
  when "commit-msg"
    check(File.binread(ARGV.fetch(0)))
  when "pre-commit"
    policy("")
    git("ls-files","-s","-z").split("\0").each do |entry|
      meta, path = entry.split("\t",2)
      check(path)
      check(git("cat-file", "blob", meta.split[1]))
    end
  when "pre-push"
    STDIN.each_line do |line|
      local, head, remote, base = line.split
      check(local)
      check(remote)
      next if head.match?(/\A0+\z/)
      policy(head)
      range = base.match?(/\A0+\z/) ? head : "#{base}..#{head}"
      git("rev-list", "--objects", range).each_line do |row|
        oid, path = row.split(" ",2)
        check(path) if path
        check(git("cat-file", "-p", oid))
      end
    end
  when "scan"
    check(STDIN.read)
  else
    abort "Unknown guard mode"
  end
end
