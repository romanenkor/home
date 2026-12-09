# home

Scripts for setting up home machines.

## Gufo on AMD Strix Halo

Run this as your regular user on x86-64 Linux. It sets up Gufo with Podman Compose and prompts for a Qwen4 quant. The default Q4 download takes about 37 GB including the image projector.

```bash
curl -fsSL https://raw.githubusercontent.com/romanenkor/home/main/setup-gufo-strix-qwen4.sh | bash
```

To skip the picker, replace `| bash` with `| bash -s -- setup UD-Q4_K_XL`.

With the default model directory, start the server with:

```bash
cd ~/models/four/.gufo && podman compose up -d
```

The API listens at `http://127.0.0.1:8080/v1`. Run `podman compose logs -f gufo` to follow startup or `podman compose down` to stop it.
