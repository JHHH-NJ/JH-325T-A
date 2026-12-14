# JH-325T-A

江河汇泓 `JH-325T-A` 的官方开发仓库，基于 Xilinx Kintex-7（`XC7K325T-2FFG676I`）纯可编程逻辑平台，聚焦高速接口验证、板级 RTL 开发与官方 Demo 交付。

## 硬件资料

开发板原理图、尺寸位号图、等长说明及管脚定义位于 [`hardware`](hardware) 目录。

## 出厂交付包（Factory Demo）

出厂验证镜像、一键烧录工具与上位机测试软件位于 [`demo/factory_demo`](demo/factory_demo)：

- `01_上位机软件/JH-325T-A出厂测试工具.exe`：PCIe XDMA 实时桌面投屏与外设一键测试上位机
- `02_FPGA镜像/`：出厂固件 `jh_325t_a_factory.bit`、`jh_325t_a_factory.mcs`、`jh_325t_a_factory.ltx`
- `03_烧写工具/`：Vivado / Vitis 一键加载脚本（`下载BIT到FPGA.bat`、`烧写Flash.bat`、`prog_bit.tcl`）
- `使用说明.txt`：板卡连接、脚本使用与常见问题说明