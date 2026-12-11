cmake_minimum_required(VERSION 3.22.1)
project(catvod_node_bridge LANGUAGES CXX)

add_library(catvod_node_bridge SHARED
    node_bridge.cpp
)

set_target_properties(catvod_node_bridge PROPERTIES
    CXX_STANDARD 17
    CXX_STANDARD_REQUIRED ON
)

find_library(log-lib log)
find_library(dl-lib dl)

target_link_libraries(catvod_node_bridge
    ${log-lib}
    ${dl-lib}
)
