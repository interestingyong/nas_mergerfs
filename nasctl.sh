#!/bin/bash
: << 'COMMENT'
 * @file nasctl.sh
 * @brief NAS集群管理脚本
 * @author ictrek
 * @version 0.1
 * @date 2025-03-28
 * @details 用于管理NAS集群的挂载点,实现自动化的集群管理
  * 配置和拉起本机的nfs-server服务导出 (nfs导出目录为$NFS_EXPORT)
  * 检测可用的节点,把节点的nfs服务挂载到本地"/mnt/mergerfs/节点”下面
  * 通过mergerfs 聚合/mnt/mergerfs下面的目录,并挂载到/home/admin/data/clusterFS
  * 处理异常逻辑
COMMENT

# 挂载点配置
MERGEFS_MOUNT="/home/admin/data/clusterFS"
CLUSTER_IPS="/run/mergerfs_cluster_ips"
DIFF_IPS="/run/mergerfs_diff_ips"
NFS_EXPORT="/home/nfs-mergerfs-export"


run_at_host() 
{
  echo "[`date `] run host shell cmd:$@"
  nsenter -m -u -i -n -p -t 1 "$@"
}

# 导出本地存储到其他节点的函数
export_local_storage_to_other_nodes()
{
  if ! showmount -e | grep -c "$NFS_EXPORT"; then
    if ! grep -q "$NFS_EXPORT" /etc/exports; then
      run_at_host sh -c "echo '$NFS_EXPORT *(rw,sync,no_subtree_check,no_root_squash)' >> /etc/exports"
    fi
    if [ ! -d "$NFS_EXPORT" ]; then
      run_at_host mkdir -p $NFS_EXPORT
    fi
    run_at_host exportfs -r
    run_at_host systemctl start nfs-server
  fi
}

# 网络检测函数
refresh_ips() {
  local iface=$(ip route | gawk '/default/{print $5;exit}')
  ip -s neigh flush dev $iface
  local local_ip=$(ip -4 addr show $iface | grep -oP '(?<=inet\s)\d+(\.\d+){3}')
  echo "$local_ip" > /tmp/current_ips
  arp-scan --localnet --interface=$iface | gawk '/^[0-9]/{print $1}' >> /tmp/current_ips
  sort -u /tmp/current_ips -o /tmp/current_ips
  
  # 检测对端nfs端口是否可以访问
  while read -r ip; do
    if ! nc -vz -w 2 "$ip" 2049 &>/dev/null; then
      sed -i "/^$ip$/d" /tmp/current_ips
      continue
    fi

    # 检查是否导出了$NFS_EXPORT
    if ! showmount -e "$ip" | grep -q "$NFS_EXPORT"; then
      sed -i "/^$ip$/d" /tmp/current_ips
    fi
  done < /tmp/current_ips

  # 找出cluster_ips中不在current_ips中的IP，存入diff_ips
  if [ -f $CLUSTER_IPS ]; then
    grep -v -F -x -f /tmp/current_ips $CLUSTER_IPS > $DIFF_IPS
  fi

  if [ ! -f $CLUSTER_IPS ] || ! diff -q <(sort /tmp/current_ips) <(sort $CLUSTER_IPS) || [ ! -s $CLUSTER_IPS ]; then
    #echo "current_ips:"
    #cat /tmp/current_ips
    #echo "cluster_ips:" 
    #cat $CLUSTER_IPS
    echo "Original /tmp/current_ips:"
    cat /tmp/current_ips
    echo "Original $CLUSTER_IPS:"
    cat $CLUSTER_IPS
    mv /tmp/current_ips $CLUSTER_IPS
    #shell check return code=0 is true
    return 0
  else
    rm /tmp/current_ips
    return 1
  fi
}

# 挂载管理
manage_nfs_mounts() {
  # 遍历$DIFF_IPS中的IP地址并卸载
  echo "Unmounting INVALID NFS mounts from $DIFF_IPS"
  while read -r ip; do
    local nfs_mount_point="/mnt/nfs-mergerfs-$ip"
      cmd="umount -fl $nfs_mount_point"
      run_at_host $cmd
  done < "$DIFF_IPS"

  echo "mounting  NFS mounts from $CLUSTER_IPS"
  # 遍历CLUSTER_IPS中的IP地址并挂载
  while read -r ip; do
    local nfs_mount_point="/mnt/nfs-mergerfs-$ip"
    if [ ! -d "$nfs_mount_point" ]; then
      cmd="mkdir -p $nfs_mount_point"
      run_at_host $cmd
    fi
    # 检查是否已经挂载
    if ! mountpoint -q "$nfs_mount_point"; then
      cmd="mount -t nfs $ip:$NFS_EXPORT $nfs_mount_point"
      run_at_host $cmd
    fi
  done < "$CLUSTER_IPS"
}

remount_mergerfs() {
  
  # 强制卸载MERGEFS_MOUNT
  umount -fl $MERGEFS_MOUNT >/dev/null 2>&1

  pkill -f 'mergerfs -o allow_other,auto_cache' -9


  # 以cluster_ips中的IP地址生成nfs_dirs
  local nfs_dirs=$(awk '{print "/mnt/nfs-mergerfs-" $0}' $CLUSTER_IPS | tr '\n' ':' | sed 's/:$//')

  # 使用mergerfs重新挂载
  if [ -n "$nfs_dirs" ]; then
    echo "Mounting $nfs_dirs to $MERGEFS_MOUNT"
    mergerfs -o allow_other,auto_cache $nfs_dirs $MERGEFS_MOUNT
  else
    echo "No NFS directories found to mount."
  fi
}

# 主循环
# /run path will not be cleanup while docker exit
rm -rf $CLUSTER_IPS 
rm -rf $DIFF_IPS 

while true; do
  export_local_storage_to_other_nodes
  echo "sleep 10s wait other node nfs-server start"
  sleep 10 # 等待其他节点nfs-server启动
  if  refresh_ips; then
    if [ ! -d "$MERGEFS_MOUNT" ]; then
      mkdir -p "$MERGEFS_MOUNT"
    fi
    manage_nfs_mounts
    remount_mergerfs
    echo "【`date`】 IPs updated, changes detected."
  else
    echo "【`date`】 No changes in IPs."
  fi
  echo "sleep 10s wait next loop"
  sleep 10
done
