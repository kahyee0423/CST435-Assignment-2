FROM python:3.11-slim

# Prevent interactive prompts during apt installation
ENV DEBIAN_FRONTEND=noninteractive

# Install OpenMPI, OpenSSH server/client, build tools, and network utilities
RUN apt-get update && apt-get install -y --no-install-recommends \
    openmpi-bin \
    libopenmpi-dev \
    openssh-server \
    openssh-client \
    build-essential \
    iputils-ping \
    procps \
    && rm -rf /var/lib/apt/lists/*

# Configure SSH for passwordless MPI communication between containers
RUN mkdir -p /var/run/sshd /root/.ssh \
    && ssh-keygen -t rsa -b 2048 -N "" -f /root/.ssh/id_rsa \
    && cp /root/.ssh/id_rsa.pub /root/.ssh/authorized_keys \
    && chmod 700 /root/.ssh \
    && chmod 600 /root/.ssh/id_rsa /root/.ssh/authorized_keys \
    && printf "Host *\n    StrictHostKeyChecking no\n    UserKnownHostsFile /dev/null\n    LogLevel ERROR\n" > /root/.ssh/config \
    && chmod 600 /root/.ssh/config \
    && sed -i 's/#PermitRootLogin prohibit-password/PermitRootLogin yes/' /etc/ssh/sshd_config \
    && sed -i 's/#PubkeyAuthentication yes/PubkeyAuthentication yes/' /etc/ssh/sshd_config \
    && sed -i 's/#PasswordAuthentication yes/PasswordAuthentication no/' /etc/ssh/sshd_config

# Install Python dependencies
WORKDIR /workspace
COPY requirements.txt /tmp/requirements.txt
RUN pip install --no-cache-dir -r /tmp/requirements.txt

# Pre-download NLTK corpora into a shared system path for offline MPI runs
ENV NLTK_DATA=/usr/local/share/nltk_data
RUN python -c "import nltk; nltk.download('stopwords', download_dir='/usr/local/share/nltk_data'); nltk.download('wordnet', download_dir='/usr/local/share/nltk_data')"

# OpenMPI settings for running cleanly inside Docker containers
ENV OMPI_ALLOW_RUN_AS_ROOT=1
ENV OMPI_ALLOW_RUN_AS_ROOT_CONFIRM=1
ENV OMPI_MCA_btl_vader_single_copy_mechanism=none
ENV OMPI_MCA_btl_tcp_if_include=eth0
ENV OMPI_MCA_oob_tcp_if_include=eth0

# Persist Python/NLTK paths and OpenMPI MCA settings for non-interactive SSH worker sessions
RUN printf "PATH=/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\nNLTK_DATA=/usr/local/share/nltk_data\n" >> /etc/environment \
    && printf "btl_vader_single_copy_mechanism = none\nbtl_tcp_if_include = eth0\noob_tcp_if_include = eth0\n" >> /etc/openmpi/openmpi-mca-params.conf

EXPOSE 22

# Keep container running with SSH daemon for MPI worker launching
CMD ["/usr/sbin/sshd", "-D"]