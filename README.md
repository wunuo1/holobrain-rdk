# HoloBrain on RDK S600

基于地平线 [HoloBrain](https://horizonrobotics.github.io/robot_lab/holobrain/) 轻量化 VLA 基座模型，在 RDK S600 高算力平台上完成环境配置、模型部署与通用抓取任务运行的示例项目。

## 简介

HoloBrain 是地平线推出的轻量化 VLA 基座模型，首创“具身感知”架构，融合多视角视觉信息与机器人运动学先验，实现更强的 **3D 空间理解与推理能力**。通过统一的混合相对动作空间，兼容单臂、双臂及移动操作平台，**打破异构硬件壁垒**。仅 **0.2B 参数**即可实现业界领先性能，在 RoboTwin 2.0、LIBERO 等基准测试中达到 **SOTA 水平**，并支持抓取、叠衣、柔性/变形物体操作等复杂长序列任务。

结合 RDK S600 高算力平台，HoloBrain 可实现**边缘端实时推理**，构建感知—决策—控制全链路低延迟闭环，加速具身智能应用落地。本项目以通用抓取任务为例，详细介绍如何在 RDK S600 平台上完成 HoloBrain 的环境配置、模型部署及任务运行。

| 项目 | 说明 |
| --- | --- |
| 适用平台 | RDK S600 Ubuntu 24.04 |
| ROS 版本 | ROS2 Jazzy |
| 模型 | [HoloBrain_v0.0_GD](https://huggingface.co/HorizonRobotics/HoloBrain_v0.0_GD) |
| 任务 | 通用物体抓取 |
| 性能（DECODE = 5） | wall=116.823ms / text=9.3007ms / enc=40.2941ms / dec=54.6188ms |

## 硬件准备

### 设备清单

| 设备名称 | 数量 |
| --- | --- |
| S600 | 1 |
| 松灵 Piper 机械臂 | 2 |
| Realsense D435i | 3 |
| [机械臂支架](https://item.taobao.com/item.htm?id=974751867024) | 1 |
| [手部相机 3D 打印件](https://github.com/HorizonRobotics/RoboOrchardHardware/blob/master/3d_print_assets/d435_wrist_camera_mount.step) | 2 |
| [头部相机 3D 打印件](https://github.com/HorizonRobotics/RoboOrchardHardware/blob/master/3d_print_assets/d435_mid_camera_mount(low).step) | 1 |
| [篮子道具-小号](https://detail.tmall.com/item.htm?id=988515313979) | 1 |

> 注：中间摄像头与左臂的变换关系对效果影响较大，请调整中间摄像头位置尽可能接近；如需确定实际变换关系，可参考下文 [手眼标定](#手眼标定)。

### 摄像头检查

```Shell
# 查看 USB 设备是否正常识别
lsusb

# 查询 Serial Number，该序列号在 HoloBrain 项目 launch.yaml 中将会用到
rs-enumerate-devices | grep Serial
```

### 配置机械臂 CAN 设备

```Shell
# 查看当前存在的 can 设备
ip link show

# 对 CAN 进行重命名，根据实际左右臂情况更改，机械臂名称为 can_left 和 can_right
sudo ip link set canx name can_left
sudo ip link set canx name can_right

# 完成 CAN 设备重命名后，配置 CAN 波特率
sudo ip link set can_left type can bitrate 1000000
sudo ip link set can_right type can bitrate 1000000

# 启动 CAN
sudo ip link set can_left up
sudo ip link set can_right up
```

> **注意：** 上述 `ip link` 配置通常只对当前系统运行周期有效。系统重启后需要重新配置，或者通过 systemd 等方式配置开机自动启动。

## 环境搭建

### 系统级依赖

```Bash
sudo apt update
sudo apt install tmux \
    ros-jazzy-foxglove-bridge \
    ros-jazzy-rosbridge-server \
    ros-jazzy-realsense2-camera
```

> **注意：** 如果 apt 提示找不到软件包，首先执行 `sudo apt update` 后重新安装。

### 克隆 RoboOrchard 仓库

```Bash
git clone https://github.com/HorizonRobotics/RoboOrchard
cd RoboOrchard
```

### 创建 Python 虚拟环境

在 RoboOrchard 根目录执行：

```Bash
# 创建前请确保 python 版本为 3.12
python3 -m venv venv/roboorchard-venv

# 激活虚拟环境，加载 ROS 2 Jazzy 环境
source venv/roboorchard-venv/bin/activate
source /opt/ros/jazzy/setup.bash
```

正常情况下终端提示符会出现：

```Plain Text
(roboorchard-venv) root@drobot:~/VLA/holobrain/RoboOrchard#
```

如果希望自动加载，也可以将相关 `source` 命令加入 `~/.bashrc`。

### 安装 RoboOrchard 开发依赖

在 RoboOrchard 根目录执行：

```Bash
# 安装 RoboOrchard Python 开发环境相关依赖、ROS 2 开发、构建以及相关系统依赖
make dev-env
make ros2-dev-env

# 安装 CPU 版本 PyTorch
pip install torch --index-url https://download.pytorch.org/whl/cpu

# RoboOrchard 应用
cd python/robo_orchard_inference_app
pip install .
```

### 构建 ROS 2 软件包

在 RoboOrchard 根目录下：

```Bash
# 确保已 source 相关环境
source venv/roboorchard-venv/bin/activate
source /opt/ros/jazzy/setup.bash

# 屏蔽 Python Warning
export PYTHONWARNINGS="ignore"

# 构建 ROS 2 功能包
make ros2-build

# 构建完成后加载 ROS 2 工作空间
source ros2_package/install/setup.bash
```

> **注意：** 如果 `make ros2-build` 报依赖缺失，建议重新执行 `make ros2-dev-env`，然后重新执行 `make ros2-build`。

### HoloBrain 项目配置

```Bash
# 进入 HoloBrain 项目目录
cd projects/HoloBrain

# 安装 HoloBrain 启动依赖
pip install -r launch/requirements.txt
```

根据具体情况更改 `launch.yaml` 配置，主要关注三组摄像头序列号 `XXX_CAMERA_SERIAL_NO`，序列号查询方式见 [摄像头检查](#摄像头检查)。

```Bash
vim projects/HoloBrain/launch/launch.yaml
```

### 文件结构

完成部署后，主要目录结构如下：

```Plain Text
RoboOrchard
|-- LICENSE
|-- Makefile
|-- README.md
|-- projects
|   `-- HoloBrain
|-- pyproject.toml
|-- python
|   `-- robo_orchard_inference_app
|-- ros2_package
|   |-- Makefile
|   |-- README.md
|   |-- build
|   |-- install
|   |-- log
|   |-- requirements.txt
|   |-- robo_orchard_data_msg_ros2
|   |-- robo_orchard_data_ros2
|   |-- robo_orchard_deploy_ros2
|   |-- robo_orchard_handeye_calib_ros2
|   |-- robo_orchard_image_tools
|   |-- robo_orchard_pico_msg_ros2
|   |-- robo_orchard_piper_msg_ros2
|   |-- robo_orchard_piper_ros2
|   |-- robo_orchard_teleop_msg_ros2
|   |-- robo_orchard_teleop_ros2
|   |-- robo_orchard_wuji_glove_msg_ros2
|   `-- robo_orchard_wuji_glove_ros2
|-- scm
|   |-- lint
|   |-- qac
|   `-- requirements.txt
`-- venv
    `-- roboorchard-venv
```

## 启动 / 停止 HoloBrain

### 1. 启动 BPU 推理服务

```Shell
# 进入 script 文件
cd holobrain_S600_S100P_0702/cpp_hbm_ucp/runtime/script

# 运行
DECODER_STEPS=5 sh run_hbm_http_server.sh
```

### 2. 启动 holobrain_app

该脚本包含 ros_bridge、camera_service、robot_control、inference 等多个功能，具体请查阅 `launch.yaml`。

打开新终端，启动：

```Bash
# 进入 RoboOrchard
cd RoboOrchard

# 启动前请确保终端已经 source 所有环境
source venv/roboorchard-venv/bin/activate
source /opt/ros/jazzy/setup.bash
source ros2_package/install/setup.bash

# 进入 projects/HoloBrain
cd projects/HoloBrain

# 启动
./launch/start.sh
```

启动后可看到 tmux 界面，点击界面底部的窗口号可查看各功能运行情况，请确保各功能运行正常。

同时在板端浏览器打开 http://localhost:8501/ ，创建用户、任务以及描述，并在右侧选择对应选项。选择完成后：

- 点击 `Start` 开始任务
- 点击 `Stop` 停止任务
- 点击 `Reset` 让机械臂归到零位

### 3. 停止

首先在 tmux 终端界面，按 `Ctrl+B`，然后再按 `D`，退出 tmux 界面。

```Shell
# 杀掉所有进程
./launch/stop.sh
```

## 量化教程

> 待补充。

## 手眼标定

用于标定左臂与中间摄像头的位置关系。

1. 标定教程参考：https://horizonrobotics.github.io/robot_lab/holobrain/real_env/modules/handeye_calib.html
2. 注意 `RoboOrchard/projects/HoloBrain/handeye_calib/launch_handeye_calib.sh` 脚本配置
3. 启动 `./launch/start.sh` 之后，启动标定服务 `bash handeye_calib/launch_handeye_calib.sh`
4. 短按机械臂上的按钮变为绿色，即可手动移动机械臂，移动至不同的位置并点击 `Record Current Pose`
5. 记录多个位置之后点击 `Save and Compute Hand-Eye Calibration`，保存标定文件到当前路径下
6. 所需物料：aruco marker 以及可粘贴 aruco marker 的支架

## FAQ

### Q：apt 找不到软件包

```
E: Unable to locate package ...
```

A：

```Bash
# 更新，然后尝试重新安装
sudo apt update
```

### Q：ROS 命令找不到

```
ros2: command not found
```

A：

```Bash
source /opt/ros/jazzy/setup.bash
# 如果是 RoboOrchard 的 ROS 2 package，还需要：
source ros2_package/install/setup.bash
```

### Q：can_left: No such device，没有 can 设备

A：

```Bash
# 检查设备
ip link

# 检查 CAN 映射
bash teleop/find-all-can-port.sh
```

确认实际 CAN 设备已经被正确重命名为 `can_left` 和 `can_right`。

### Q：相机没有图像

A：

```Bash
# 首先检查，确认相机被正常识别
rs-enumerate-devices

# 然后检查
ros2 topic list | grep image

# 再检查具体图像 Topic
ros2 topic hz <image_topic>
ros2 topic info <image_topic> -v
```

重点检查：

1. USB 连接是否正常
2. 是否使用 USB 3.0
3. Serial Number 是否配置正确
4. ROS 2 RealSense driver 是否正常启动

### Q：NumPy / OpenCV / SciPy 版本冲突

A：

```Bash
pip install \
    "numpy==1.26.4" \
    "opencv-python<4.11" \
    "scipy<1.14" \
    "numpydantic<1.7"
```

---

> 本 README 整理自飞书云文档《S600案例-holobrain》。原文中的展示图片为飞书内链（需登录访问），此处已省略，仅保留命令、链接、规格数据与说明文字。
