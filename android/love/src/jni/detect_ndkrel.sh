# $1 = source.properties
# $2 = NDK version to be checked

if [ $# -ne 2 ]; then
    echo "unknown"
    exit 1
fi

ndkVersion=$(sed -n 's/.*Pkg\.Revision = \([0-9][0-9]*\).*/\1/p' "$1" | head -n 1)

if [ "$ndkVersion" -ge "$2" ]; then
    echo "yes"
else
    echo "no"
fi
