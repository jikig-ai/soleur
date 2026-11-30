#!/usr/bin/env bash
N=rspk12787; docker rm -f $N-box $N-pga $N-pgb $N-redis; docker network rm $N-net
