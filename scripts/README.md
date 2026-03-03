## 反复重装 + 板端测试 + MD5 对比脚本

### 你要做的事

每一轮流程如下：

- 在本机执行安装命令（默认是 `./PackageInstaller.exe -id 162731 -ip 192.168.52.103 -t 4 -r 0 -os 1`）
- telnet 到板端 `192.168.52.220`（默认用户 `root`，空密码）
- 板端执行：
  - `mkdir -p /mnt/nfs`
  - `mount -t nfs -o nolock 192.168.9.12:/data/public/01_SA6941_ISP/nfs/zhaowei/for_6951_fpga /mnt/nfs`
  - `cd /mnt/nfs/ip_sdk_265_failed/14400668/`
  - `./test`
  - `md5sum out.1 out.2`
- 如果 `out.1/out.2` 的 MD5 一致，则进入下一轮；不一致则立即停止并保留日志

### 依赖安装（Ubuntu/Debian）

```bash
sudo apt-get update
sudo apt-get install -y expect telnet
```

### 运行

在仓库根目录执行：

```bash
./scripts/reinstall_and_md5_check.sh
```

### 常用参数示例

- 改 telnet 目标 IP：

```bash
./scripts/reinstall_and_md5_check.sh --host 192.168.52.220
```

- 只跑 10 轮：

```bash
./scripts/reinstall_and_md5_check.sh --max-iters 10
```

- 修改板端 NFS 源/工作目录：

```bash
./scripts/reinstall_and_md5_check.sh \
  --nfs-src 192.168.9.12:/data/public/01_SA6941_ISP/nfs/zhaowei/for_6951_fpga \
  --workdir /mnt/nfs/ip_sdk_265_failed/14400668
```

### 日志

默认会生成到：

- `./logs/md5_loop_YYYYmmdd_HHMMSS/`
  - `install_<轮次>.log`
  - `telnet_<轮次>.log`
  - `md5_history.csv`

