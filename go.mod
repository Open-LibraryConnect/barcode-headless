module github.com/je4/barcode-headless

go 1.27.2

require (
	emperror.dev/errors v0.8.1
	github.com/BurntSushi/toml v1.6.0
	github.com/Open-LibraryConnect/go-libraryclient v0.0.0
	github.com/beevik/ntp v1.6.0
	github.com/je4/utils/v2 v2.0.71
	github.com/rs/zerolog v1.35.1
	github.com/stretchr/testify v1.12.1
	go.bug.st/serial v1.8.0
	go.ub.unibas.ch/cloud/certloader/v2 v2.0.29
	go.ub.unibas.ch/library-infrastructure/wsbrokerclient v0.0.0-20261102112902-b3737d5b0631
)

require (
	filippo.io/edwards25519 v1.2.0 // indirect
	github.com/coder/websocket v1.8.15 // indirect
	github.com/go-logr/logr v1.4.4 // indirect
	github.com/golang-jwt/jwt/v5 v5.3.1 // indirect
	github.com/google/certificate-transparency-go v1.4.0 // indirect
	github.com/je4/trustutil/v2 v2.0.31 // indirect
	github.com/mattn/go-colorable v0.1.16 // indirect
	github.com/mattn/go-isatty v0.0.24 // indirect
	github.com/pkg/errors v0.9.1 // indirect
	github.com/smallstep/certinfo v1.18.0 // indirect
	go.step.sm/crypto v0.92.1 // indirect
	go.ub.unibas.ch/cloud/minivaultclient v1.0.12 // indirect
	go.uber.org/multierr v1.11.0 // indirect
	go.yaml.in/yaml/v3 v3.0.5 // indirect
	golang.org/x/crypto v0.59.0 // indirect
	golang.org/x/exp v0.0.0-20261128033645-f63ec7c7eed0 // indirect
	golang.org/x/net v0.63.0 // indirect
	golang.org/x/sys v0.50.0 // indirect
	golang.org/x/text v0.44.0 // indirect
	google.golang.org/protobuf v1.36.12 // indirect
	gopkg.in/yaml.v3 v3.0.1 // indirect
	k8s.io/klog/v2 v2.140.0 // indirect
)

replace github.com/Open-LibraryConnect/go-libraryclient => ../go-libraryclient
