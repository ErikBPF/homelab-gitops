package alerting_test

import (
	"bytes"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"text/template"
	"time"
)

type alert struct {
	Status                                  string
	Labels, Annotations                     map[string]string
	Values                                  map[string]float64
	StartsAt, EndsAt                        time.Time
	GeneratorURL, DashboardURL, ValueString string
}
type alerts []alert

func (a alerts) Firing() (out alerts) {
	for _, v := range a {
		if v.Status == "firing" {
			out = append(out, v)
		}
	}
	return
}
func (a alerts) Resolved() (out alerts) {
	for _, v := range a {
		if v.Status == "resolved" {
			out = append(out, v)
		}
	}
	return
}

func TestDiscordMessage(t *testing.T) {
	source, err := exec.Command("yq", "-r", ".templates[0].template", "../platform/monitoring/files/alerting/templates.yaml").Output()
	if err != nil {
		t.Fatal(err)
	}
	tmpl, err := template.New("discord").Parse(string(source))
	if err != nil {
		t.Fatal(err)
	}
	start := time.Date(2026, 9, 7, 12, 0, 0, 0, time.UTC)
	firing := alert{Status: "firing", Labels: map[string]string{"host": "kepler", "cluster": "homelab", "severity": "warning", "source_ip": "SECRET_IP", "ssh_user": "SECRET_USER", "fingerprint": "SECRET_FP"}, Annotations: map[string]string{"summary": "Backup age 10d exceeds 9d; pending 1h", "error": "SECRET_ERROR"}, StartsAt: start, GeneratorURL: "https://grafana.example/alerting/grafana/backup/view", ValueString: "SECRET_VALUE"}
	resolved := firing
	resolved.Status, resolved.EndsAt = "resolved", start.Add(time.Hour)
	title, runbook := "Backup stale", "https://example.com/runbook"
	render := func(name string, list alerts) string {
		t.Helper()
		var out bytes.Buffer
		data := struct {
			Alerts                          alerts
			CommonLabels, CommonAnnotations map[string]string
		}{list, map[string]string{"alertname": title}, map[string]string{"runbook_url": runbook}}
		if err := tmpl.ExecuteTemplate(&out, name, data); err != nil {
			t.Fatal(err)
		}
		return out.String()
	}
	source, err = exec.Command("yq", "-er", `.groups[].rules[] | select(.uid == "security-observation-unhealthy") | .annotations.summary`, "../platform/monitoring/files/alerting/observation-rules.yaml").Output()
	if err != nil {
		t.Fatal(err)
	}
	observation := template.Must(template.New("observation").Parse("{{$labels := .Labels}}{{$values := .Values}}" + string(source)))
	for expiry, want := range map[string]string{
		"due":     "Harbor robot expiry (due) — 3 affected. Seven days or less remain.",
		"expired": "Harbor robot expiry (expired) — 3 affected.",
		"unknown": "Harbor robot expiry (unknown) — 3 affected.",
		"":        "Check the harbor report and its collection time.",
	} {
		a := firing
		a.Labels = map[string]string{"source": "harbor", "robot": "PRIVATE"}
		if expiry != "" {
			a.Labels["expiry"] = expiry
		}
		var rendered bytes.Buffer
		err := observation.Execute(&rendered, map[string]any{
			"Labels": a.Labels, "Values": map[string]any{"B": map[string]int{"Value": 3}},
		})
		if err != nil {
			t.Fatal(err)
		}
		a.Annotations = map[string]string{"summary": rendered.String()}
		got := render("homelab.discord.message", alerts{a})
		if !strings.Contains(got, want) || strings.Contains(got, "PRIVATE") {
			t.Errorf("unexpected Harbor message for %q: %s", expiry, got)
		}
	}
	source, err = exec.Command("yq", "-er", `.groups[].rules[] | select(.uid == "approle-reader-expiry") | .annotations.summary`, "../platform/monitoring/files/alerting/observation-rules.yaml").Output()
	if err != nil {
		t.Fatal(err)
	}
	reader := template.Must(template.New("reader").Funcs(template.FuncMap{
		"toTime": func(v float64) time.Time { return time.Unix(int64(v), 0) },
	}).Parse("{{$labels := .Labels}}{{$values := .Values}}" + string(source)))
	const deadline = 1799059845
	for _, tc := range []struct {
		values map[string]float64
		want   string
	}{
		{map[string]float64{"D": 4, "E": deadline}, "4 IDs listed"},
		{map[string]float64{"D": 1, "E": deadline}, "1 ID listed"},
		{map[string]float64{"D": -1, "E": 0}, "Inventory unavailable"},
		{map[string]float64{"D": 0, "E": 0}, "No IDs listed"},
		{map[string]float64{"D": 7}, "7 IDs listed"},
		{map[string]float64{"E": deadline}, "Inventory unavailable"},
		{nil, "Inventory unavailable"},
	} {
		values := map[string]map[string]float64{"B": {"Value": 3}}
		for ref, v := range tc.values {
			values[ref] = map[string]float64{"Value": v}
		}
		a := firing
		a.Labels = map[string]string{"reader": "harbor-kepler"}
		var rendered bytes.Buffer
		if err := reader.Execute(&rendered, map[string]any{"Labels": a.Labels, "Values": values}); err != nil {
			t.Fatal(err)
		}
		a.Annotations = map[string]string{"summary": rendered.String()}
		got := render("homelab.discord.message", alerts{a})
		if !strings.Contains(got, tc.want) || !strings.Contains(got, "harbor-kepler") ||
			!strings.Contains(got, "installed") || strings.Contains(got, "1970") ||
			strings.Contains(got, "Earliest listed expiry: unknown") != (tc.values["E"] == 0) ||
			strings.Contains(got, "2027-01-04 10:50 UTC") != (tc.values["E"] > 0) {
			t.Errorf("unexpected reader message: %s", got)
		}
	}
	message := render("homelab.discord.message", alerts{firing, resolved})
	for _, want := range []string{"kepler", "homelab", "warning", "2026-09-07 12:00 UTC", "2026-09-07 13:00 UTC", "Previous condition:", "https://example.com/runbook", "docs/alerting.md", "Backup age 10d"} {
		if !strings.Contains(message, want) {
			t.Errorf("message missing %q", want)
		}
	}
	for _, forbidden := range []string{"SECRET_", "<no value>", "0001-01-01"} {
		if strings.Contains(message, forbidden) {
			t.Errorf("message contains %q", forbidden)
		}
	}
	ssh := firing
	summary := template.Must(template.New("summary").Parse("{{$labels := .}}" + orionField(t, ".annotations.summary")))
	var text bytes.Buffer
	if err := summary.Execute(&text, map[string]string{"ssh_reason": "unexpected source"}); err != nil {
		t.Fatal(err)
	}
	ssh.Annotations = map[string]string{"event_class": orionField(t, ".annotations.event_class"), "summary": text.String()}
	ssh.Values = map[string]float64{"B": 3}
	ssh.Labels = map[string]string{"host": "orion", "severity": "warning", "auth_method": "publickey", "source_ip": "SECRET_IP", "ssh_user": "SECRET_USER", "fingerprint": "SECRET_FP"}
	message = render("homelab.discord.message", alerts{ssh})
	for _, want := range []string{"orion", "warning", "unexpected source", "publickey", "3 in 5m", "[Rule]"} {
		if !strings.Contains(message, want) || strings.Contains(message, "SECRET_") {
			t.Fatalf("unsafe or incomplete SSH notification, expected %q", want)
		}
	}
	if title := render("homelab.discord.title", alerts{firing, resolved}); !strings.Contains(title, "FIRING (1)") || !strings.Contains(title, "RESOLVED (1)") {
		t.Errorf("mixed title: %s", title)
	}
	if title := render("homelab.discord.title", alerts{resolved}); !strings.Contains(title, "RESOLVED (1)") {
		t.Errorf("resolved title: %s", title)
	}
	resolved.Labels = map[string]string{"instance": "endeavour"}
	if message := render("homelab.discord.message", alerts{resolved}); !strings.Contains(message, "endeavour") || strings.Contains(message, "🔴") {
		t.Errorf("resolved instance fallback: %s", message)
	}
	if message := render("homelab.discord.message", nil); strings.Contains(message, "<no value>") {
		t.Errorf("empty group: %s", message)
	}
	missing := firing
	missing.Labels, missing.Annotations = map[string]string{"datasource_uid": "prometheus"}, map[string]string{"error": "SECRET_ERROR"}
	message = render("homelab.discord.message", alerts{missing})
	if !strings.Contains(message, "prometheus") || !strings.Contains(message, "Summary unavailable") || strings.Contains(message, "SECRET_") {
		t.Errorf("unsafe or empty missing-summary fallback: %s", message)
	}
	var many alerts
	for i := 0; i < 20; i++ {
		a := firing
		a.Annotations = map[string]string{"summary": strings.Repeat("x", 1000)}
		a.Labels = map[string]string{"host": strings.Repeat("h", 100), "cluster": strings.Repeat("c", 100), "datasource_uid": strings.Repeat("d", 100), "severity": "critical"}
		many = append(many, a)
		a.Status, a.EndsAt = "resolved", start.Add(time.Hour)
		many = append(many, a)
	}
	message = render("homelab.discord.message", many)
	if len(message) > 4096 || !strings.Contains(message, "omitted") || !strings.Contains(message, "[Rule]") {
		t.Errorf("unbounded or undiscoverable truncation: %d bytes", len(message))
	}
	// Titles and runbook URLs are curated provisioning, not arbitrary labels.
	// Test their actual source maxima with the fully populated oversized group.
	files, err := filepath.Glob("../platform/monitoring/files/alerting/*rules.yaml")
	if err != nil || len(files) == 0 {
		t.Fatal("no alert rule files", err)
	}
	for _, path := range files {
		for field, longest := range map[string]*string{".title": &title, ".annotations.runbook_url // \"\"": &runbook} {
			values, err := exec.Command("yq", "-r", ".groups[].rules[] | "+field, path).Output()
			if err != nil {
				t.Fatal(err)
			}
			for _, value := range strings.Split(strings.TrimSpace(string(values)), "\n") {
				if len(value) > len(*longest) {
					*longest = value
				}
			}
		}
	}
	message = render("homelab.discord.message", many)
	if len(message) > 4096 || len(render("homelab.discord.title", many)) > 256 {
		t.Errorf("source title/runbook exceed Discord bounds: message=%d", len(message))
	}
}

func orionField(t *testing.T, path string) string {
	t.Helper()
	out, err := exec.Command("yq", "-er", `.groups[].rules[] | select(.uid == "security-orion-ssh-login") | `+path, "../platform/monitoring/files/alerting/rules.yaml").CombinedOutput()
	if err != nil {
		t.Fatalf("missing Orion rule %s: %s", path, out)
	}
	return strings.TrimSpace(string(out))
}
func TestOrionSSH(t *testing.T) {
	expr := orionField(t, ".data[0].model.expr")
	for _, part := range []string{`{source="journal",host="orion"}`, `|~ "^Accepted (publickey|password) for "`, `| ssh_reason != "expected"`, "[5m]"} {
		if !strings.Contains(expr, part) {
			t.Fatalf("missing %s", part)
		}
	}
	body := strings.Split(expr, "`")
	if len(body) != 5 {
		t.Fatalf("expected parser and identity template in %s", expr)
	}
	parser := regexp.MustCompile(body[1])
	identity := template.Must(template.New("identity").Parse(body[3]))
	label := orionField(t, ".labels.severity")
	if strings.Contains(label, "$labels") {
		t.Fatal("file provisioning can interpolate severity variables")
	}
	severity := template.Must(template.New("severity").Funcs(template.FuncMap{"match": regexp.MatchString}).Parse(label))
	const backup = "svc-discovery-orion-pgbackup"
	const key = "SHA256:OkFKD67Vz/Uma1LHTN829GQ5wKOzdPm2d2i/SiW2T6o"
	const admin = "SHA256:dlP1RdOO0EGo0EG2wj4E4xdE0E4W9oZdnKj3Zlb8anI"
	const builder = "SHA256:yN35MzSBBHtltRVeH+3ycr5PFAULXZCwDmC1QQfQeCc"
	for _, c := range []struct{ user, ip, key, want string }{
		{backup, "100.103.52.100", key, "expected"},
		{backup, "100.103.52.101", key, "warning"},
		{backup, "100.103.52.100", admin, "high"},
		{"other", "100.103.52.100", key, "high"},
		{"nix-ssh", "192.168.10.245", builder, "expected"},
		{"nix-ssh", "192.168.10.210", builder, "warning"},
		{"nix-ssh", "192.168.10.210", "SHA256:Ixft/lqjUKkRnz2x/Y6DN0OTIHm3djakcxG7G6kDlQs", "expected"},
		{"erik", "100.90.113.117", admin, "expected"},
		{"erik", "192.168.10.245", "SHA256:unknown", "high"},
		{"erik", "10.0.0.2", admin, "warning"},
		{"erik", "100.128.0.1", admin, "critical"},
		{"erik", "2001:db8::1", admin, "critical"},
		{"root", "192.168.10.245", admin, "critical"},
		{backup, "100.103.52.100", "", "critical"},
		{backup, "100.103.52.100", "missing", "high"},
	} {
		method, suffix := "publickey", ": ED25519 "+c.key
		if c.key == "missing" {
			suffix = ""
		} else if c.key == "" {
			method, suffix = "password", ""
		}
		line := "Accepted " + method + " for " + c.user + " from " + c.ip + " port 1234 ssh2" + suffix
		fields := map[string]string{}
		for i, value := range parser.FindStringSubmatch(line) {
			fields[parser.SubexpNames()[i]] = value
		}
		var result bytes.Buffer
		if err := identity.Execute(&result, fields); err != nil {
			t.Fatal(err)
		}
		if result.String() != "expected" {
			fields["ssh_reason"] = result.String()
			result.Reset()
			if err := severity.Execute(&result, map[string]any{"Labels": fields}); err != nil {
				t.Fatal(err)
			}
		}
		if result.String() != c.want {
			t.Errorf("%s from %s: got %q, want %s", c.user, c.ip, result.String(), c.want)
		}
	}
}

func TestUniFiReceiptSummary(t *testing.T) {
	source, err := exec.Command("yq", "-er", `.groups[].rules[] | select(.uid == "wazuh-unifi-ingestion-silent") | .annotations.summary`, "../platform/monitoring/files/alerting/wazuh-rules.yaml").Output()
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("values", "")
	summary := template.Must(template.New("summary").Parse(os.ExpandEnv(string(source))))
	for count, want := range map[int]string{1: "Routine UniFi syslog reached Loki", 0: "No routine receipt either", -1: "Routine receipt status unknown"} {
		values := map[string]any{}
		if count >= 0 {
			values["D"] = map[string]float64{"Value": float64(count)}
		}
		var rendered bytes.Buffer
		if err := summary.Execute(&rendered, map[string]any{"Values": values}); err != nil {
			t.Fatal(err)
		}
		if !strings.Contains(rendered.String(), want) || !strings.Contains(rendered.String(), "No UniFi CEF receipt") {
			t.Errorf("unexpected summary for %d: %s", count, rendered.String())
		}
	}
}
