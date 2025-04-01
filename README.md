# 宿主机编译docker需要配置
- 第一次访问 命令行login dockerhub
  输入： docker login  
  账号密码:  ictrek_wy  Ictrek@2023

- cat /etc/docker/daemon.json
# {
    "dns": ["8.8.8.8", "1.1.1.1"],
    "log-opts": {
        "max-size": "100m",
        "max-file": "3"
    },
    "insecure-registries": [],
    "registry-mirrors": [
        "https://docker.mirrors.ustc.edu.cn",
        "https://hub-mirror.c.163.com"
    ]
}


- mkdir -p /etc/systemd/system/docker.service.d
    如下的是我的vpn服务。

# cat /etc/systemd/system/docker.service.d/proxy.conf
[Service]
Environment="HTTP_PROXY=http://192.168.1.201:8889"
Environment="HTTPS_PROXY=http://192.168.1.201:8889"

systemctl daemon-reload
systemctl restart docker

# 镜像制作
- http://gitlab.ictrek.local/ictrek-sw/nas_mergerfs.git
- cd nas_mergerfs
- docker build -t registry.ictrek.local:80/ictrek/nas_ctl:latest -f dockerFile . --no-cache
- docker image prune -f 清理none的镜像
- 如果build报错 手动docker pull ubuntu:22.04拉取下


# 镜像导出和导入
- docker save -o  nas_ctl.tar registry.ictrek.local:80/ictrek/nas_ctl:latest
    - du -sh nas_ctl.tar
        285M    nas_ctl.tar
- gzip nas_ctl.tar   
    - du -sh nas_ctl.tar.gz
        119M    nas_ctl.tar.gz
- docker load -i nas_ctl.tar

# 导入压缩包形式的镜像文件
    wget files.ictrek.internal 
    docker load -i nas_ctl.tar.gz
   

# 部署流程
- wget nas_ctl.tar.gz的包
- docker pull 华为dockerhub 需上传images
- 创建容器模式为除手动停止外，故障被docker服务拉起
- mkdir -p /home/admin/data/
- docker run -d   --net=host --restart=unless-stopped --pid=host  --privileged --mount type=bind,source=/home/admin/data/,target=/home/admin/data/,bind-propagation=rshared --mount type=bind,source=/mnt,target=/mnt,bind-propagation=rshared -v/var/logs:/var/logs -v/run:/run  -v/etc:/tmp/etc --name nas_mergerfs  registry.ictrek.local:80/ictrek/nas_ctl:latest
- systemctl enable docker


# 暂时不使用k8s托管
    使用unless-stopped策略 , 让docker负责拉起， 且手动stop能停止（always模式） 
    docker inspect nas_ctl | grep RestartPolicy -A 3
            "RestartPolicy": {
                "Name": "unless-stopped",
                "MaximumRetryCount": 0
            },


# 卸载流程
- 删除容器
    docker rm nas_mergerfs -f
- 删除镜像
    docker rmi  registry.ictrek.local:80/ictrek/nas_ctl:latest
- 删除空悬镜像
    docker image prune -f  
- 清理所有未使用的镜像、容器和网络
     docker system prune -af  



# 调试容器
docker exec -it nas_mergerfs bash 
pkill -f nasctl -9
 bash -x /usr/local/bin/nasctl.sh
 