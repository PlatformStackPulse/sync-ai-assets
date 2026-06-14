// sync-assets — merge AI-assistant assets into their global homes.
//
// Two commands:
//
//	claude   Discover Claude assets (skills, agents, commands, workflows,
//	         scripts, schemas, registries, memory, docs, root files) under a
//	         source tree and merge-copy them into ~/.claude.
//
//	codex    Discover ChatGPT Codex assets (AGENTS.md, agents/*.toml, prompts,
//	         skills, rules) under a source tree and merge-copy them into ~/.codex.
//
// Both DISCOVER -> print a tree -> MERGE (never delete, never touch
// runtime/secret files). Mirrors sync-claude-assets.sh / sync-codex-assets.sh.
//
// Usage:
//
//	sync-assets claude [--dest DIR] [--dry-run] [--force] [-y] [SOURCE]
//	sync-assets codex  [--dest DIR] [--dry-run] [--force] [-y] [SOURCE]
//
// SOURCE is the source root to scan; it defaults to the current directory.
package main

import (
	"bufio"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

// --------------------------------------------------------------------------- //
// colours (only when stdout is a tty)
// --------------------------------------------------------------------------- //
var (
	bB, bDIM, bG, bY, bC, bR string
)

func initColours() {
	if fi, err := os.Stdout.Stat(); err == nil && (fi.Mode()&os.ModeCharDevice) != 0 {
		bB, bDIM, bG, bY, bC, bR =
			"\033[1m", "\033[2m", "\033[32m", "\033[33m", "\033[36m", "\033[0m"
	}
}

var prune = map[string]bool{"node_modules": true, ".git": true}

// version is overridden at build time via -ldflags "-X main.version=...".
var version = "dev"

// --------------------------------------------------------------------------- //
// options shared by both commands
// --------------------------------------------------------------------------- //
type opts struct {
	src, dest     string
	dryRun, force bool
	yes           bool
}

func bindFlags(fs *flag.FlagSet, defaultDest string) *opts {
	o := &opts{}
	home, _ := os.UserHomeDir()
	fs.StringVar(&o.src, "src", "",
		"same as the positional SOURCE (back-compat alias)")
	fs.StringVar(&o.dest, "dest", filepath.Join(home, defaultDest),
		"destination home (default: ~/"+defaultDest+")")
	fs.BoolVar(&o.dryRun, "dry-run", false, "discover + tree only; copy nothing")
	fs.BoolVar(&o.force, "force", false, "overwrite dest files even if newer")
	fs.BoolVar(&o.yes, "yes", false, "skip confirmation prompt")
	fs.BoolVar(&o.yes, "y", false, "skip confirmation prompt (shorthand)")
	return o
}

// parseArgs parses flags that may be interleaved with positional arguments.
// Go's flag package stops at the first non-flag token, so we loop: parse, peel
// off the next positional, then parse the remainder. This lets flags appear in
// any position (e.g. "claude /path --dry-run"), matching the bash/Python CLIs.
func parseArgs(fs *flag.FlagSet, args []string) []string {
	var positional []string
	for {
		fs.Parse(args)
		args = fs.Args()
		if len(args) == 0 {
			break
		}
		positional = append(positional, args[0])
		args = args[1:]
	}
	return positional
}

// resolveSrc fixes o.src: positional SOURCE wins, then the --src alias, then the
// current directory.
func resolveSrc(positional []string, o *opts) {
	if len(positional) > 0 && positional[0] != "" {
		o.src = positional[0]
	} else if o.src == "" {
		o.src, _ = os.Getwd()
	}
}

// --------------------------------------------------------------------------- //
// generic filesystem helpers
// --------------------------------------------------------------------------- //

// findDirs returns directories whose basename is in names (pruning vendored trees).
func findDirs(root string, names map[string]bool) []string {
	var out []string
	filepath.WalkDir(root, func(path string, d os.DirEntry, err error) error {
		if err != nil || !d.IsDir() {
			return nil
		}
		if prune[d.Name()] {
			return filepath.SkipDir
		}
		if names[d.Name()] {
			out = append(out, path)
		}
		return nil
	})
	sort.Strings(out)
	return out
}

// findFiles returns files named exactly `name` (pruning vendored trees).
func findFiles(root, name string) []string {
	var out []string
	filepath.WalkDir(root, func(path string, d os.DirEntry, err error) error {
		if err != nil {
			return nil
		}
		if d.IsDir() && prune[d.Name()] {
			return filepath.SkipDir
		}
		if !d.IsDir() && d.Name() == name {
			out = append(out, path)
		}
		return nil
	})
	sort.Strings(out)
	return out
}

func excluded(name string, patterns []string) bool {
	for _, p := range patterns {
		if ok, _ := filepath.Match(p, name); ok {
			return true
		}
	}
	return false
}

// copyFile copies preserving mtime; skips if dest newer unless force (rsync -u).
func copyFile(src, dst string, force bool) error {
	si, err := os.Stat(src)
	if err != nil {
		return err
	}
	if !force {
		if di, err := os.Stat(dst); err == nil && !si.ModTime().After(di.ModTime()) {
			return nil
		}
	}
	if err := os.MkdirAll(filepath.Dir(dst), 0o755); err != nil {
		return err
	}
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.OpenFile(dst, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, si.Mode())
	if err != nil {
		return err
	}
	if _, err := io.Copy(out, in); err != nil {
		out.Close()
		return err
	}
	if err := out.Close(); err != nil {
		return err
	}
	return os.Chtimes(dst, si.ModTime(), si.ModTime())
}

// mergeTree recursively merges src into dst (no deletes, honouring excludes).
func mergeTree(src, dst string, patterns []string, force bool) error {
	info, err := os.Stat(src)
	if err != nil || !info.IsDir() {
		return nil
	}
	return filepath.WalkDir(src, func(path string, d os.DirEntry, err error) error {
		if err != nil {
			return nil
		}
		if d.IsDir() {
			if excluded(d.Name(), patterns) {
				return filepath.SkipDir
			}
			return nil
		}
		if excluded(d.Name(), patterns) {
			return nil
		}
		rel, _ := filepath.Rel(src, path)
		return copyFile(path, filepath.Join(dst, rel), force)
	})
}

func dedup(items []string) []string {
	seen := map[string]bool{}
	var out []string
	for _, it := range items {
		if !seen[it] {
			seen[it] = true
			out = append(out, it)
		}
	}
	sort.Strings(out)
	return out
}

func listNames(dir string) []string {
	var out []string
	entries, err := os.ReadDir(dir)
	if err != nil {
		return out
	}
	for _, e := range entries {
		if e.Name() != ".DS_Store" {
			out = append(out, e.Name())
		}
	}
	return out
}

func subDirs(dir string) []string {
	var out []string
	entries, _ := os.ReadDir(dir)
	for _, e := range entries {
		if e.IsDir() {
			out = append(out, e.Name())
		}
	}
	return out
}

func isDir(p string) bool  { fi, err := os.Stat(p); return err == nil && fi.IsDir() }
func isFile(p string) bool { fi, err := os.Stat(p); return err == nil && !fi.IsDir() }

func rel(base, p string) string { r, _ := filepath.Rel(base, p); return r }

func printCategory(cat string, items []string) {
	if len(items) == 0 {
		return
	}
	fmt.Printf("%s├─ %s/%s %s(%d)%s\n", bB, cat, bR, bDIM, len(items), bR)
	for i, it := range items {
		lead := "│  ├─"
		if i == len(items)-1 {
			lead = "│  └─"
		}
		fmt.Printf("%s %s\n", lead, it)
	}
}

func countEntries(dir string) int {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return 0
	}
	return len(entries)
}

func confirm(dest string, yes bool) bool {
	if yes {
		return true
	}
	fmt.Printf("Merge these assets into %s? [y/N] ", dest)
	r := bufio.NewReader(os.Stdin)
	line, _ := r.ReadString('\n')
	return strings.EqualFold(strings.TrimSpace(line), "y")
}

// --------------------------------------------------------------------------- //
// command: claude
// --------------------------------------------------------------------------- //
var (
	claudeCategories = []string{"agents", "commands", "workflows", "scripts",
		"schemas", "registries", "memory", "docs"}
	claudeRootGlobs = []string{"*.md", "*.yaml", "*.yml", "*.prompt"}
	claudeExcludes  = []string{".DS_Store", "*.lock", "node_modules", ".git",
		"settings.json", "settings.local.json", "scheduled_tasks.lock",
		"__pycache__", "*.pyc"}
	claudeRootSkip = map[string]bool{"settings.json": true, "settings.local.json": true}
)

func runClaude(o *opts) int {
	src, _ := filepath.Abs(o.src)
	dest := o.dest

	fmt.Printf("%sClaude asset sync%s\n", bB, bR)
	fmt.Printf("  %ssource     :%s %s\n", bDIM, bR, src)
	fmt.Printf("  %sdestination:%s %s\n\n", bDIM, bR, dest)

	containers := findDirs(src, map[string]bool{".claude": true, ".agents": true})
	skillFiles := findFiles(src, "SKILL.md")
	skillSet := map[string]bool{}
	var skillDirs []string
	for _, f := range skillFiles {
		d := filepath.Dir(f)
		if !skillSet[d] {
			skillSet[d] = true
			skillDirs = append(skillDirs, d)
		}
	}
	sort.Strings(skillDirs)

	if len(containers) == 0 && len(skillDirs) == 0 {
		fmt.Fprintf(os.Stderr, "No Claude assets found under %s\n", src)
		return 1
	}

	fmt.Printf("%sDiscovered source containers (.claude / .agents):%s\n", bB, bR)
	for _, c := range containers {
		fmt.Printf("  %s%s%s\n", bC, rel(src, c), bR)
	}
	fmt.Printf("\n%sDiscovered skill folders (with SKILL.md): %s%d%s\n\n", bB, bY, len(skillDirs), bR)

	fmt.Printf("%sPlanned merge into %s (canonical layout):%s\n", bB, dest, bR)
	fmt.Printf("%s.claude/%s\n", bB, bR)
	var skillNames []string
	for _, d := range skillDirs {
		skillNames = append(skillNames, filepath.Base(d))
	}
	printCategory("skills", dedup(skillNames))
	for _, cat := range claudeCategories {
		var names []string
		for _, c := range containers {
			if sub := filepath.Join(c, cat); isDir(sub) {
				names = append(names, listNames(sub)...)
			}
		}
		printCategory(cat, dedup(names))
	}

	var rootFiles []string
	for _, c := range containers {
		if filepath.Base(c) != ".claude" {
			continue
		}
		for _, e := range listNames(c) {
			if isFile(filepath.Join(c, e)) {
				for _, g := range claudeRootGlobs {
					if ok, _ := filepath.Match(g, e); ok {
						rootFiles = append(rootFiles, e)
						break
					}
				}
			}
		}
	}
	rootNames := dedup(rootFiles)
	if len(rootNames) > 0 {
		fmt.Printf("%s└─ <root files>%s %s(%d)%s\n", bB, bR, bDIM, len(rootNames), bR)
		for _, n := range rootNames {
			fmt.Printf("   • %s\n", n)
		}
	}
	fmt.Println()

	if o.dryRun {
		fmt.Printf("%s--dry-run: nothing copied.%s\n", bY, bR)
		return 0
	}
	if !confirm(dest, o.yes) {
		fmt.Println("Aborted.")
		return 0
	}

	fmt.Printf("\n%sCopying...%s\n", bB, bR)
	os.MkdirAll(filepath.Join(dest, "skills"), 0o755)
	for _, d := range skillDirs {
		mergeTree(d, filepath.Join(dest, "skills", filepath.Base(d)), claudeExcludes, o.force)
	}
	fmt.Printf("  %s✓%s skills        (%d folders)\n", bG, bR, len(skillDirs))

	for _, cat := range claudeCategories {
		n := 0
		for _, c := range containers {
			if isDir(filepath.Join(c, cat)) {
				mergeTree(filepath.Join(c, cat), filepath.Join(dest, cat), claudeExcludes, o.force)
				n++
			}
		}
		if n > 0 {
			fmt.Printf("  %s✓%s %-13s(%d source(s))\n", bG, bR, cat, n)
		}
	}

	for _, c := range containers {
		if filepath.Base(c) != ".claude" {
			continue
		}
		for _, e := range listNames(c) {
			p := filepath.Join(c, e)
			if !isFile(p) || claudeRootSkip[e] || strings.HasSuffix(e, ".lock") {
				continue
			}
			matched := false
			for _, g := range claudeRootGlobs {
				if ok, _ := filepath.Match(g, e); ok {
					matched = true
					break
				}
			}
			if matched {
				copyFile(p, filepath.Join(dest, e), o.force)
			}
		}
	}
	fmt.Printf("  %s✓%s root files\n", bG, bR)

	fmt.Printf("\n%sResult — %s:%s\n", bB, dest, bR)
	for _, cat := range append([]string{"skills"}, claudeCategories...) {
		d := filepath.Join(dest, cat)
		if isDir(d) {
			fmt.Printf("  %s%-12s%s %d entries\n", bC, cat+"/", bR, countEntries(d))
		}
	}
	fmt.Printf("\n%s%sDone.%s Claude assets merged into %s.\n", bG, bB, bR, dest)
	return 0
}

// --------------------------------------------------------------------------- //
// command: codex
// --------------------------------------------------------------------------- //
var (
	codexKnown    = []string{"agents", "prompts", "skills", "rules"}
	codexExcludes = []string{".DS_Store", "*.lock", "node_modules", ".git",
		"config.toml", "auth.json", "*.sqlite", "*.sqlite-shm", "*.sqlite-wal",
		"installation_id", "session_index.jsonl", ".codex-global-state.json*",
		"models_cache.json", "__pycache__", "*.pyc", "sessions", "cache",
		"shell_snapshots", "tmp", ".tmp"}
	codexSecretRoot = map[string]bool{"config.toml": true, "auth.json": true,
		"installation_id": true, "session_index.jsonl": true,
		"models_cache.json": true, ".personality_migration": true}
)

func slug(relPath string) string {
	s := strings.TrimSuffix(relPath, "/AGENTS.md")
	s = strings.ReplaceAll(s, "/", "-")
	return strings.ReplaceAll(s, " ", "-")
}

func runCodex(o *opts) int {
	src, _ := filepath.Abs(o.src)
	dest := o.dest

	fmt.Printf("%sCodex asset sync%s\n", bB, bR)
	fmt.Printf("  %ssource     :%s %s\n", bDIM, bR, src)
	fmt.Printf("  %sdestination:%s %s\n\n", bDIM, bR, dest)

	containers := findDirs(src, map[string]bool{".codex": true})
	agentsMd := findFiles(src, "AGENTS.md")
	if len(containers) == 0 && len(agentsMd) == 0 {
		fmt.Fprintf(os.Stderr, "No Codex assets found under %s\n", src)
		return 1
	}

	var globalAgents, projectAgents []string
	for _, f := range agentsMd {
		if isDir(filepath.Join(filepath.Dir(f), ".codex")) {
			globalAgents = append(globalAgents, f)
		} else {
			projectAgents = append(projectAgents, f)
		}
	}

	fmt.Printf("%sDiscovered .codex containers:%s\n", bB, bR)
	if len(containers) == 0 {
		fmt.Printf("  %s(none)%s\n", bDIM, bR)
	}
	for _, c := range containers {
		fmt.Printf("  %s%s%s\n", bC, rel(src, c), bR)
	}
	fmt.Printf("\n%sDiscovered AGENTS.md files: %s%d%s\n", bB, bY, len(agentsMd), bR)
	for _, f := range globalAgents {
		fmt.Printf("  %sglobal %s %s\n", bG, bR, rel(src, f))
	}
	for _, f := range projectAgents {
		fmt.Printf("  %sproject%s %s\n", bDIM, bR, rel(src, f))
	}
	fmt.Println()

	catSet := map[string]bool{}
	for _, c := range containers {
		for _, s := range subDirs(c) {
			catSet[s] = true
		}
	}
	var ordered []string
	for _, k := range codexKnown {
		if catSet[k] {
			ordered = append(ordered, k)
		}
	}
	var extras []string
	for s := range catSet {
		known := false
		for _, k := range codexKnown {
			if s == k {
				known = true
			}
		}
		if !known {
			extras = append(extras, s)
		}
	}
	sort.Strings(extras)
	ordered = append(ordered, extras...)

	fmt.Printf("%sPlanned merge into %s (canonical Codex layout):%s\n", bB, dest, bR)
	fmt.Printf("%s.codex/%s\n", bB, bR)
	if len(globalAgents) > 0 {
		fmt.Printf("%s├─ AGENTS.md%s %s(<- %s)%s\n", bB, bR, bDIM, rel(src, globalAgents[0]), bR)
	}
	for _, cat := range ordered {
		var names []string
		for _, c := range containers {
			if sub := filepath.Join(c, cat); isDir(sub) {
				names = append(names, listNames(sub)...)
			}
		}
		printCategory(cat, dedup(names))
	}
	if len(projectAgents) > 0 {
		var names []string
		for _, f := range projectAgents {
			names = append(names, slug(rel(src, f))+".md")
		}
		printCategory("AGENTS.d", names)
	}
	fmt.Println()

	if o.dryRun {
		fmt.Printf("%s--dry-run: nothing copied.%s\n", bY, bR)
		return 0
	}
	if !confirm(dest, o.yes) {
		fmt.Println("Aborted.")
		return 0
	}

	fmt.Printf("\n%sCopying...%s\n", bB, bR)
	os.MkdirAll(dest, 0o755)

	for _, cat := range ordered {
		n := 0
		for _, c := range containers {
			if isDir(filepath.Join(c, cat)) {
				mergeTree(filepath.Join(c, cat), filepath.Join(dest, cat), codexExcludes, o.force)
				n++
			}
		}
		if n > 0 {
			fmt.Printf("  %s✓%s %s/  (%d source(s))\n", bG, bR, cat, n)
		}
	}

	for _, c := range containers {
		for _, e := range listNames(c) {
			p := filepath.Join(c, e)
			if isFile(p) && !codexSecretRoot[e] && !strings.Contains(e, ".sqlite") {
				copyFile(p, filepath.Join(dest, e), o.force)
			}
		}
	}

	if len(globalAgents) > 0 {
		copyFile(globalAgents[0], filepath.Join(dest, "AGENTS.md"), o.force)
		fmt.Printf("  %s✓%s AGENTS.md  (<- %s)\n", bG, bR, rel(src, globalAgents[0]))
		for _, extra := range globalAgents[1:] {
			copyFile(extra, filepath.Join(dest, "AGENTS.d", slug(rel(src, extra))+".md"), o.force)
		}
	}
	if len(projectAgents) > 0 {
		for _, f := range projectAgents {
			copyFile(f, filepath.Join(dest, "AGENTS.d", slug(rel(src, f))+".md"), o.force)
		}
		fmt.Printf("  %s✓%s AGENTS.d/  (%d project file(s))\n", bG, bR, len(projectAgents))
	}

	fmt.Printf("\n%sResult — %s:%s\n", bB, dest, bR)
	if isFile(filepath.Join(dest, "AGENTS.md")) {
		fmt.Printf("  %sAGENTS.md%s\n", bC, bR)
	}
	for _, cat := range append(ordered, "AGENTS.d") {
		d := filepath.Join(dest, cat)
		if isDir(d) {
			fmt.Printf("  %s%-10s%s %d entries\n", bC, cat+"/", bR, countEntries(d))
		}
	}
	fmt.Printf("\n%s%sDone.%s Codex assets merged into %s.\n", bG, bB, bR, dest)
	return 0
}

// --------------------------------------------------------------------------- //
// entrypoint
// --------------------------------------------------------------------------- //
func usage() {
	fmt.Fprintf(os.Stderr, `sync-assets %s — merge Claude/Codex assets into their global homes.

Usage:
  sync-assets claude [SOURCE] [flags]
  sync-assets codex  [SOURCE] [flags]

  SOURCE        source root to scan (default: current directory)
                flags and SOURCE may appear in any order

Flags:
  --dest DIR    destination home (default: ~/.claude or ~/.codex)
  --dry-run     discover + tree only; copy nothing
  --force       overwrite dest files even if newer
  -y, --yes     skip confirmation prompt
`, version)
}

func main() {
	initColours()
	if len(os.Args) < 2 {
		usage()
		os.Exit(2)
	}
	switch os.Args[1] {
	case "claude":
		fs := flag.NewFlagSet("claude", flag.ExitOnError)
		o := bindFlags(fs, ".claude")
		resolveSrc(parseArgs(fs, os.Args[2:]), o)
		os.Exit(runClaude(o))
	case "codex":
		fs := flag.NewFlagSet("codex", flag.ExitOnError)
		o := bindFlags(fs, ".codex")
		resolveSrc(parseArgs(fs, os.Args[2:]), o)
		os.Exit(runCodex(o))
	case "-h", "--help", "help":
		usage()
		os.Exit(0)
	case "-v", "--version", "version":
		fmt.Printf("sync-assets %s\n", version)
		os.Exit(0)
	default:
		fmt.Fprintf(os.Stderr, "unknown command: %s\n\n", os.Args[1])
		usage()
		os.Exit(2)
	}
}
